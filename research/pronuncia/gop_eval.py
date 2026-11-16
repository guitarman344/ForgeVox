"""Giudice a fonemi: modello acustico wav2vec2 che riconosce fonemi (CTC), senza modello linguistico.
Per ogni parola confronta la verosimiglianza della sequenza di fonemi attesa con quella delle varianti
"all'italiana" (un fonema cambiato, tolto o aggiunto). Le varianti non devono essere parole vere.
Uso: python gop_eval.py <cartella_corpus> <cmudict.dict> [manifest.json]"""
import json, os, re, sys, glob
import numpy as np, torch
from scipy.io import wavfile
import torch.nn.functional as F
from transformers import Wav2Vec2ForCTC

NAME = "facebook/wav2vec2-lv-60-espeak-cv-ft"
corpus, dict_path = sys.argv[1], sys.argv[2]
man_name = sys.argv[3] if len(sys.argv) > 3 else "manifest.json"
from huggingface_hub import snapshot_download
snap = snapshot_download(NAME, local_files_only=True)      # dove l'ha messo la cache di Hugging Face
vocab = json.load(open(os.path.join(snap, "vocab.json")))
model = Wav2Vec2ForCTC.from_pretrained(snap).eval()
BLANK = model.config.pad_token_id

IPA = {"AA": "ɑː", "AE": "æ", "AH0": "ə", "AH": "ʌ", "AO": "ɔː", "AW": "aʊ", "AY": "aɪ", "EH": "ɛ", "ER0": "ɚ", "ER": "ɜː",
       "EY": "eɪ", "IH": "ɪ", "IY": "iː", "OW": "oʊ", "OY": "ɔɪ", "UH": "ʊ", "UW": "uː", "B": "b", "CH": "tʃ", "D": "d",
       "DH": "ð", "F": "f", "G": "ɡ", "HH": "h", "JH": "dʒ", "K": "k", "L": "l", "M": "m", "N": "n", "NG": "ŋ", "P": "p",
       "R": "ɹ", "S": "s", "SH": "ʃ", "T": "t", "TH": "θ", "V": "v", "W": "w", "Y": "j", "Z": "z", "ZH": "ʒ",
       "RR": "r", "RF": "ɾ", "E": "e", "A": "a"}        # in più: r vibrata, r battuta, vocali italiane
missing = [v for v in IPA.values() if v not in vocab]
if missing: print("ATTENZIONE, simboli non nel vocabolario:", missing, flush=True)
VOW = {"AA","AE","AH","AO","AW","AY","EH","ER","EY","IH","IY","OW","OY","UH","UW"}

def tok(p):
    b = re.sub(r"\d", "", p)
    key = p if p in IPA else b
    if b in ("AH", "ER") and p.endswith("0"): key = b + "0"
    return vocab.get(IPA[key])

def lexicon(path):
    lex = {}
    for line in open(path, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if not line: continue
        w, *ph = line.split()
        if "(" not in w: lex[w] = ph
    return lex
lex = lexicon(dict_path)

def variants(ph):
    """(tipo, descrizione, fonemi) per una parola."""
    b = [re.sub(r"\d", "", p) for p in ph]
    for i, p in enumerate(b):
        def sub(q, kind, d): return (kind, d, ph[:i] + [q] + ph[i+1:])
        if p == "TH":
            for q in ("T", "S", "F"): yield sub(q, "th", f"θ→{IPA[q]}")
        if p == "DH":
            for q in ("D", "Z"): yield sub(q, "th", f"ð→{IPA[q]}")
        if p == "HH": yield ("h", "h muta", ph[:i] + ph[i+1:])
        if p == "IH": yield sub("IY1", "shortLong", "ɪ→iː")
        if p == "IY": yield sub("IH1", "shortLong", "iː→ɪ")
        if p == "UH": yield sub("UW1", "shortLong", "ʊ→uː")
        if p == "UW": yield sub("UH1", "shortLong", "uː→ʊ")
        if p == "AE":
            yield sub("EH1", "ae", "æ→ɛ")
        if p == "AH" and not ph[i].endswith("0"):
            for q in ("AA1", "AO1", "UW1", "UH1"): yield sub(q, "strut", f"ʌ→{IPA[q[:-1]]}")
        if p == "R":
            yield sub("RR", "r", "ɹ→r vibrata"); yield sub("RF", "r", "ɹ→ɾ")
        if p == "Z" and i == len(b) - 1: yield sub("S", "voicing", "z→s")
        if p == "NG" and i == len(b) - 1: yield ("ng", "ŋ→ŋɡ", ph + ["G"])
    if b and b[-1] not in VOW:
        yield ("finalConsonant", "consonante finale caduta", ph[:-1])
        for q in ("AH0", "E", "A"): yield ("addedVowel", f"vocale aggiunta {IPA[q]}", ph + [q])
        if len(b) >= 2 and b[-2] not in VOW: yield ("finalConsonant", "penultima consonante caduta", ph[:-2] + ph[-1:])

def norm(s): return re.sub(r"[^a-z' ]", "", s.lower()).strip()

@torch.no_grad()
def ctc_logp(logp, seqs):
    """log P(sequenza | audio) per più sequenze di token."""
    T = logp.shape[0]
    n = len(seqs)
    L = max(len(s) for s in seqs)
    tg = torch.zeros(n, L, dtype=torch.long)
    for k, s in enumerate(seqs): tg[k, :len(s)] = torch.tensor(s)
    loss = F.ctc_loss(logp.unsqueeze(1).expand(T, n, -1), tg, torch.full((n,), T), torch.tensor([len(s) for s in seqs]),
                      blank=BLANK, reduction="none", zero_infinity=True)
    return (-loss).tolist()

manifest = json.load(open(os.path.join(corpus, man_name)))
out = []
for k, it in enumerate(manifest):
    sr, x = wavfile.read(os.path.join(corpus, it["file"]))
    x = x.astype(np.float64) / (32768.0 if x.dtype == np.int16 else 1.0)
    if x.ndim > 1: x = x.mean(1)
    if sr != 16000:
        import scipy.signal as ss
        x = ss.resample_poly(x, 16000, sr)
    x = (x - x.mean()) / (x.std() + 1e-9)
    with torch.no_grad():
        logits = model(torch.tensor(x, dtype=torch.float32).unsqueeze(0)).logits[0]
    logp = torch.log_softmax(logits, -1)
    words = [norm(w) for w in it["expected"].split()]
    prons = [lex.get(w) for w in words]
    canon = [[tok(p) for p in pr] if pr else [] for pr in prons]
    flat = lambda parts: [t for part in parts for t in part if t is not None]
    seqs, meta = [flat(canon)], []
    for i, pr in enumerate(prons):
        if not pr: continue
        for kind, desc, vp in variants(pr):
            seqs.append(flat(canon[:i] + [[tok(p) for p in vp]] + canon[i+1:])); meta.append((i, kind, desc))
    lps = ctc_logp(logp, seqs)
    base = lps[0]
    per = [{"word": w, "delta": None, "cand": None, "kind": None, "cands": []} for w in words]
    for (i, kind, desc), lp in zip(meta, lps[1:]):
        d = lp - base
        per[i]["cands"].append({"cand": desc, "kind": kind, "delta": d, "prior": 0.0})
        if per[i]["delta"] is None or d > per[i]["delta"]: per[i].update(delta=d, cand=desc, kind=kind)
    out.append({"id": it["id"], "base": base, "frames": int(logp.shape[0]), "words": per})
    if k % 24 == 0: print(k, "/", len(manifest), flush=True)
json.dump(out, open(os.path.join(corpus, man_name.replace("manifest", "hyp_gop")), "w"), indent=1)
print("fatto")
