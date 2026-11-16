"""Aiutante di VoxForge per la pronuncia: due giudici che lavorano per ipotesi.
- Fonemi (wav2vec2 CTC): TH, H, vocali brevi/lunghe, R vibrata, /ŋɡ/, vocale aggiunta.
- Whisper con correzione della preferenza linguistica: scambi che producono un'altra parola vera
  (vocali, /æ/, consonante finale).
Protocollo: una riga JSON in ingresso {"id", "wav", "words": [...]}, una in uscita
{"id", "findings": [{"index", "kind", "desc", "score", "strong", "source", "heardAs"}], "verify": [{"index", "score"}], "seconds"}.
In ingresso è facoltativo "heard": {"indice": "parola capita dal riconoscitore" oppure null se saltata}: per quelle parole
"verify" dice se l'audio sostiene davvero la versione del riconoscitore (> 0) o quella attesa (< 0).
Avvio: python pron_judge.py <cmudict.dict>   (variabile VOXFORGE_HF_CACHES: cartelle "hub" separate da a capo)
"""
import json, os, re, sys, time

def emit(o):
    sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n"); sys.stdout.flush()

try:
    import numpy as np, torch
    import torch.nn.functional as F
    from scipy.io import wavfile
    from scipy.signal import resample_poly
    from huggingface_hub import snapshot_download
    from transformers import Wav2Vec2ForCTC, WhisperForConditionalGeneration, WhisperProcessor
except Exception as e:
    emit({"ready": False, "error": f"Librerie Python mancanti: {e}"}); sys.exit(1)

torch.set_num_threads(max(2, (os.cpu_count() or 4) // 2))
PHONE_MODEL = "facebook/wav2vec2-lv-60-espeak-cv-ft"
WHISPER_MODEL = "openai/whisper-base"

# soglie tarate sul corpus sintetico (research/pronuncia): da rivedere sulla voce vera
PHONE_KINDS = {"th": 2.0, "h": 2.0, "shortLong": 2.0, "ng": 2.0, "r": 2.5, "addedVowel": 3.0}
PHONE_STRONG = 4.0
WHISPER_LAMBDA, WHISPER_TAU, WHISPER_STRONG = 0.5, 1.0, 3.0

def find(name):
    caches = [c for c in os.environ.get("VOXFORGE_HF_CACHES", "").split("\n") if c]
    if os.environ.get("HF_HOME"): caches.append(os.path.join(os.environ["HF_HOME"], "hub"))
    caches.append(os.path.expanduser("~/.cache/huggingface/hub"))
    for c in caches:
        try: return snapshot_download(name, local_files_only=True, cache_dir=c)
        except Exception: pass
    return None

VOW = {"AA","AE","AH","AO","AW","AY","EH","ER","EY","IH","IY","OW","OY","UH","UW"}
IPA = {"AA": "ɑː", "AE": "æ", "AH0": "ə", "AH": "ʌ", "AO": "ɔː", "AW": "aʊ", "AY": "aɪ", "EH": "ɛ", "ER0": "ɚ", "ER": "ɜː",
       "EY": "eɪ", "IH": "ɪ", "IY": "iː", "OW": "oʊ", "OY": "ɔɪ", "UH": "ʊ", "UW": "uː", "B": "b", "CH": "tʃ", "D": "d",
       "DH": "ð", "F": "f", "G": "ɡ", "HH": "h", "JH": "dʒ", "K": "k", "L": "l", "M": "m", "N": "n", "NG": "ŋ", "P": "p",
       "R": "ɹ", "S": "s", "SH": "ʃ", "T": "t", "TH": "θ", "V": "v", "W": "w", "Y": "j", "Z": "z", "ZH": "ʒ",
       "RR": "r", "RF": "ɾ", "E": "e", "A": "a"}

def load_dict(path):
    lex, rev = {}, {}
    for line in open(path, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if not line: continue
        w, *ph = line.split()
        w = re.sub(r"\(\d+\)$", "", w)
        lex.setdefault(w, []).append(ph)
        rev.setdefault(tuple(re.sub(r"\d", "", p) for p in ph), []).append(w)
    return lex, rev

def phone_variants(ph):
    """(tipo, descrizione, fonemi) — varianti "all'italiana" giudicate dal modello a fonemi."""
    b = [re.sub(r"\d", "", p) for p in ph]
    for i, p in enumerate(b):
        def sub(q, kind, d): return (kind, d, ph[:i] + [q] + ph[i+1:])
        if p == "TH":
            for q in ("T", "S", "F"): yield sub(q, "th", f"θ→{IPA[q]}")
        if p == "DH":
            for q in ("D", "Z"): yield sub(q, "th", f"ð→{IPA[q]}")
        if p == "HH": yield ("h", "h muta", ph[:i] + ph[i+1:])
        if p == "IH": yield sub("IY1", "shortLong", "ɪ→iː")
        if p == "UH": yield sub("UW1", "shortLong", "ʊ→uː")
        if p == "R":
            yield sub("RR", "r", "r vibrata"); yield sub("RF", "r", "r battuta")
        if p == "NG" and i == len(b) - 1: yield ("ng", "ŋ→ŋɡ", ph + ["G"])
    if b and b[-1] not in VOW:
        for q in ("AH0", "E", "A"): yield ("addedVowel", f"+{IPA[q]}", ph + [q])

def word_variants(ph):
    """(tipo, fonemi senza accento) — scambi che Whisper giudica se danno una parola vera."""
    b = [re.sub(r"\d", "", p) for p in ph]
    for i, p in enumerate(b):
        def sub(q): return tuple(b[:i] + [q] + b[i+1:])
        if p == "TH":
            for q in ("T", "S", "F"): yield "th", sub(q)
        if p == "DH":
            for q in ("D", "Z"): yield "th", sub(q)
        if p == "HH": yield "h", tuple(b[:i] + b[i+1:])
        if p == "IH": yield "shortLong", sub("IY")
        if p == "UH": yield "shortLong", sub("UW")
        if p == "AE": yield "ae", sub("EH")
        if p == "AH":
            for q in ("AA", "AO", "UW", "UH"): yield "strut", sub(q)
    if b and b[-1] not in VOW:
        yield "finalConsonant", tuple(b[:-1])
        if len(b) >= 2 and b[-2] not in VOW: yield "finalConsonant", tuple(b[:-2] + b[-1:])

def confusables(word, lex, rev, cap=6):
    out = {}
    own = {tuple(re.sub(r"\d", "", p) for p in ph) for ph in lex.get(word, [])}
    for ph in lex.get(word, [])[:1]:
        for kind, q in word_variants(ph):
            if q in own: continue
            for w in rev.get(q, []):
                if w != word and w.isalpha() and len(w) <= len(word) + 2 and w not in out: out[w] = kind
    return sorted(out.items(), key=lambda kv: (len(kv[0]), kv[0]))[:cap]

def read_wav(path):
    sr, x = wavfile.read(path)
    x = x.astype(np.float64)
    if x.ndim > 1: x = x.mean(1)
    if np.abs(x).max() > 1.5: x /= 32768.0
    if sr != 16000: x = resample_poly(x, 16000, sr)
    return x.astype(np.float32)

t0 = time.time()
lex, rev = load_dict(sys.argv[1])
phone_dir, whisper_dir = find(PHONE_MODEL), find(WHISPER_MODEL)
phone = wproc = whisper = None
problems = []
if phone_dir:
    try:
        vocab = json.load(open(os.path.join(phone_dir, "vocab.json")))
        phone = Wav2Vec2ForCTC.from_pretrained(phone_dir).eval()
        BLANK = phone.config.pad_token_id
    except Exception as e: problems.append(f"modello a fonemi: {str(e)[:200]}")
else: problems.append("modello a fonemi non trovato (disco esterno scollegato?)")
if whisper_dir:
    try:
        wproc = WhisperProcessor.from_pretrained(whisper_dir)
        whisper = WhisperForConditionalGeneration.from_pretrained(whisper_dir).eval()
        wtok = wproc.tokenizer
        wtok.set_prefix_tokens(language="en", task="transcribe", predict_timestamps=False)
        with torch.no_grad():
            enc0 = whisper.model.encoder(wproc(np.zeros(16000, dtype=np.float32), sampling_rate=16000, return_tensors="pt").input_features).last_hidden_state
    except Exception as e: whisper = None; problems.append(f"Whisper: {str(e)[:200]}")
else: problems.append("Whisper base non trovato")
if phone is None and whisper is None:
    emit({"ready": False, "error": "; ".join(problems)}); sys.exit(1)
emit({"ready": True, "phone": phone is not None, "whisper": whisper is not None, "problems": problems, "seconds": round(time.time() - t0, 1)})

def tok(p):
    b = re.sub(r"\d", "", p)
    key = b + "0" if b in ("AH", "ER") and p.endswith("0") else (p if p in IPA else b)
    return vocab.get(IPA[key])

@torch.no_grad()
def judge_phones(x, words):
    xn = (x - x.mean()) / (x.std() + 1e-9)
    logp = torch.log_softmax(phone(torch.tensor(xn).unsqueeze(0)).logits[0], -1)
    prons = [(lex.get(w) or [None])[0] for w in words]
    canon = [[tok(p) for p in pr] if pr else [] for pr in prons]
    flat = lambda parts: [t for part in parts for t in part if t is not None]
    seqs, meta = [flat(canon)], []
    for i, pr in enumerate(prons):
        if not pr: continue
        for kind, desc, vp in phone_variants(pr):
            seqs.append(flat(canon[:i] + [[tok(p) for p in vp]] + canon[i+1:])); meta.append((i, kind, desc))
    if len(seqs[0]) == 0 or not meta: return {}
    T, n = logp.shape[0], len(seqs)
    L = max(len(s) for s in seqs)
    tg = torch.zeros(n, L, dtype=torch.long)
    for k, s in enumerate(seqs): tg[k, :len(s)] = torch.tensor(s)
    lp = -F.ctc_loss(logp.unsqueeze(1).expand(T, n, -1), tg, torch.full((n,), T), torch.tensor([len(s) for s in seqs]),
                     blank=BLANK, reduction="none", zero_infinity=True)
    best = {}
    for (i, kind, desc), v in zip(meta, (lp[1:] - lp[0]).tolist()):
        if v > PHONE_KINDS.get(kind, 9e9) and (i not in best or v > best[i]["score"]):
            best[i] = {"index": i, "kind": kind, "desc": desc, "score": round(v, 2), "strong": v > PHONE_STRONG, "source": "fonemi", "heardAs": None}
    return best

@torch.no_grad()
def wlogp(enc, text):
    ids = wtok(" " + text).input_ids
    logits = whisper(encoder_outputs=(enc,), decoder_input_ids=torch.tensor([ids[:-1]])).logits
    lp = torch.log_softmax(logits, -1).gather(-1, torch.tensor([ids[1:]]).unsqueeze(-1)).squeeze(-1)[0]
    return float(lp[3:].sum())

_prior = {}
def prior(text):
    if text not in _prior:
        if len(_prior) > 5000: _prior.clear()
        _prior[text] = wlogp(enc0, text)
    return _prior[text]

@torch.no_grad()
def judge_whisper(x, words, heard):
    """Restituisce (errori per ipotesi, verifica delle parole che il riconoscitore ha capito diverse o saltato).
    Verifica > 0: l'audio sostiene la versione del riconoscitore più di quella attesa."""
    enc = whisper.model.encoder(wproc(x, sampling_rate=16000, return_tensors="pt").input_features).last_hidden_state
    line = " ".join(words)
    base, pbase = wlogp(enc, line), prior(line)
    verify = {}
    for i, h in (heard or {}).items():
        i = int(i)
        if not (0 <= i < len(words)): continue
        v = " ".join(words[:i] + ([h.lower()] if h else []) + words[i+1:])
        if not v: continue
        verify[i] = round((wlogp(enc, v) - base) - WHISPER_LAMBDA * (prior(v) - pbase), 2)
    best = {}
    for i, w in enumerate(words):
        for cand, kind in confusables(w, lex, rev):
            v = " ".join(words[:i] + [cand] + words[i+1:])
            s = (wlogp(enc, v) - base) - WHISPER_LAMBDA * (prior(v) - pbase)
            if s > WHISPER_TAU and (i not in best or s > best[i]["score"]):
                best[i] = {"index": i, "kind": kind, "desc": cand, "score": round(s, 2), "strong": s > WHISPER_STRONG, "source": "whisper", "heardAs": cand}
    return best, verify

for raw in sys.stdin:
    raw = raw.strip()
    if not raw: continue
    try:
        req = json.loads(raw)
        t = time.time()
        x = read_wav(req["wav"])[: 16000 * 30]
        words = [w.lower() for w in req["words"]]
        out = {}
        if phone is not None: out.update(judge_phones(x, words))
        verify = None
        if whisper is not None:
            found, verify = judge_whisper(x, words, req.get("heard"))
            for i, f in found.items():
                # se i due giudici concordano sul tipo l'errore è forte; altrimenti vince il più sicuro nel suo campo
                if i in out and out[i]["kind"] == f["kind"]: out[i]["strong"] = True; out[i]["heardAs"] = f["heardAs"]
                elif i not in out: out[i] = f
        emit({"id": req.get("id"), "findings": [out[i] for i in sorted(out)],
              "verify": None if verify is None else [{"index": i, "score": v} for i, v in sorted(verify.items())],
              "seconds": round(time.time() - t, 2)})
    except Exception as e:
        emit({"id": (req.get("id") if isinstance(locals().get("req"), dict) else None), "error": str(e)[:300], "findings": []})
