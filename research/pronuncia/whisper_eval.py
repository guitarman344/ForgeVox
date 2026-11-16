"""Whisper (base, già in cache) sul corpus: trascrizione libera e giudizio per ipotesi.
Uso: python whisper_eval.py <cartella_corpus> <cmudict.dict> [modello]"""
import json, os, re, sys
import numpy as np, soundfile as sf, torch
from transformers import WhisperForConditionalGeneration, WhisperProcessor
from confusables import load, confusables

corpus, dict_path = sys.argv[1], sys.argv[2]
name = sys.argv[3] if len(sys.argv) > 3 else "openai/whisper-base"
os.environ.setdefault("HF_HUB_OFFLINE", "1")
proc = WhisperProcessor.from_pretrained(name)
model = WhisperForConditionalGeneration.from_pretrained(name).eval()
tok = proc.tokenizer
tok.set_prefix_tokens(language="en", task="transcribe", predict_timestamps=False)
lex, rev = load(dict_path)
manifest = json.load(open(os.path.join(corpus, "manifest.json")))

def norm(s): return re.sub(r"[^a-z' ]", "", s.lower()).strip()

@torch.no_grad()
def logp(enc, text):
    ids = tok(" " + text).input_ids            # [sot, en, transcribe, notimestamps, …, eot]
    labels = torch.tensor([ids[1:]])
    dec_in = torch.tensor([ids[:-1]])
    logits = model(encoder_outputs=(enc,), decoder_input_ids=dec_in).logits
    lp = torch.log_softmax(logits, -1).gather(-1, labels.unsqueeze(-1)).squeeze(-1)[0]
    return float(lp[3:].sum())                 # solo i token del testo (e la fine)

# "audio vuoto": 30 s di silenzio, per misurare cosa preferisce il decodificatore a prescindere dal suono
with torch.no_grad():
    enc0 = model.model.encoder(proc(np.zeros(16000, dtype=np.float32), sampling_rate=16000, return_tensors="pt").input_features).last_hidden_state
_prior = {}
def prior(text):
    if text not in _prior: _prior[text] = logp(enc0, text)
    return _prior[text]

out_open, out_hyp = [], []
for k, it in enumerate(manifest):
    x, sr = sf.read(os.path.join(corpus, it["file"]))
    feats = proc(x.astype(np.float32), sampling_rate=sr, return_tensors="pt").input_features
    with torch.no_grad():
        enc = model.model.encoder(feats).last_hidden_state
        gen = model.generate(feats, language="en", task="transcribe", max_new_tokens=60)
    heard = norm(tok.decode(gen[0], skip_special_tokens=True))
    out_open.append({"id": it["id"], "file": it["file"], "expected": it["expected"], "heard": heard})
    words = it["expected"].split()
    base = logp(enc, it["expected"])
    pbase = prior(it["expected"])
    per_word = []
    for i, w in enumerate(words):
        best, cands = None, []
        for cand, kind in confusables(norm(w), lex, rev):
            v = " ".join(words[:i] + [cand] + words[i+1:])
            d = logp(enc, v) - base
            dp = prior(v) - pbase          # preferenza del solo modello linguistico (senza audio)
            cands.append({"cand": cand, "kind": kind, "delta": d, "prior": dp})
            if best is None or d > best[0]: best = (d, cand, kind)
        per_word.append({"word": norm(w), "delta": best[0] if best else None, "cand": best[1] if best else None,
                         "kind": best[2] if best else None, "cands": cands})
    out_hyp.append({"id": it["id"], "base": base, "words": per_word})
    if k % 24 == 0: print(k, "/", len(manifest), flush=True)

json.dump(out_open, open(os.path.join(corpus, "manifest_whisper.json"), "w"), indent=1)
json.dump(out_hyp, open(os.path.join(corpus, "hyp_whisper.json"), "w"), indent=1)
print("fatto")
