"""Aiutante di ForgeVox: trova quando il cantante dice ogni parola del testo nella traccia voce di un brano dell'utente.
1. Whisper trascrive la voce con i tempi: serve a capire quali righe del testo sono cantate (le altre si scartano) e a controllare.
2. Il modello a fonemi (wav2vec2 CTC) allinea quelle righe alla voce, parola per parola.
Avvio: python align_song.py <cmudict.dict> <voce.wav>, con [["parola", ...] per ogni riga] in JSON su stdin.
Uscita, una riga JSON per volta: {"progress": 0..1}, poi {"lines": [null | [[inizio, fine] | null per parola]]} oppure {"error": "..."}.
"""
import difflib, json, os, re, sys

def emit(o):
    sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n"); sys.stdout.flush()

try:
    import numpy as np, torch
    import torchaudio.functional as TF
    from scipy.io import wavfile
    from scipy.signal import resample_poly
    from huggingface_hub import snapshot_download
    from transformers import Wav2Vec2ForCTC, pipeline
except Exception as e:
    emit({"error": f"Librerie Python mancanti: {e}"}); sys.exit(1)

SR, HOP = 16000, 320
DEV = "mps" if torch.backends.mps.is_available() else "cpu"
IPA = {"AA": "ɑː", "AE": "æ", "AH0": "ə", "AH": "ʌ", "AO": "ɔː", "AW": "aʊ", "AY": "aɪ", "EH": "ɛ", "ER0": "ɚ", "ER": "ɜː",
       "EY": "eɪ", "IH": "ɪ", "IY": "iː", "OW": "oʊ", "OY": "ɔɪ", "UH": "ʊ", "UW": "uː", "B": "b", "CH": "tʃ", "D": "d",
       "DH": "ð", "F": "f", "G": "ɡ", "HH": "h", "JH": "dʒ", "K": "k", "L": "l", "M": "m", "N": "n", "NG": "ŋ", "P": "p",
       "R": "ɹ", "S": "s", "SH": "ʃ", "T": "t", "TH": "θ", "V": "v", "W": "w", "Y": "j", "Z": "z", "ZH": "ʒ"}

def find(name):
    caches = [c for c in os.environ.get("FORGEVOX_HF_CACHES", "").split("\n") if c] + [os.path.expanduser("~/.cache/huggingface/hub")]
    for c in caches:
        try: return snapshot_download(name, local_files_only=True, cache_dir=c)
        except Exception: pass
    raise RuntimeError(f"modello {name} non trovato (disco esterno scollegato?)")

def load_dict(path):
    lex = {}
    for line in open(path, encoding="utf-8"):
        w, *ph = line.split("#")[0].split() or [""]
        if ph: lex.setdefault(w, ph)
    return lex

def lookup(lex, w):
    if w in lex: return lex[w]
    if w.endswith("in'"): return lex.get(w[:-1] + "g")
    if w.endswith("'s") and w[:-2] in lex: return lex[w[:-2]] + ["Z"]
    return None

def emissions(x, path):
    model = Wav2Vec2ForCTC.from_pretrained(path).eval().to(DEV)
    size, pad, blank = 20 * SR, 2 * SR, model.config.pad_token_id
    out = torch.full((len(x) // HOP + 1, model.config.vocab_size), -12.0); out[:, blank] = 0
    a = 0
    with torch.no_grad():
        while True:
            s, end = x[a:a + size], a + size >= len(x)
            if len(s) >= SR // 2:
                s = (s - s.mean()) / (s.std() + 1e-9)
                l = torch.log_softmax(model(torch.tensor(s)[None].to(DEV)).logits[0].float(), -1).cpu()
                lo, hi = (0 if a == 0 else pad // HOP), (l.shape[0] if end else (size - pad) // HOP)
                n = min(hi, out.shape[0] - a // HOP)
                out[a // HOP + lo:a // HOP + n] = l[lo:n]
            emit({"progress": round(0.05 + 0.25 * min(1, (a + size) / len(x)), 3)})
            if end: return out, blank
            a += size - 2 * pad

def main():
    lines = [[w.lower() for w in l] for l in json.load(sys.stdin)]
    lex = load_dict(sys.argv[1])
    sr, x = wavfile.read(sys.argv[2])
    x = x.astype(np.float32) / (32768.0 if x.dtype == np.int16 else 1.0)
    if x.ndim > 1: x = x.mean(1)
    if sr != SR: x = resample_poly(x, SR, sr).astype(np.float32)
    phone_dir, whisper_dir = find("facebook/wav2vec2-lv-60-espeak-cv-ft"), find("openai/whisper-base")
    emit({"progress": 0.05})
    vocab = json.load(open(os.path.join(phone_dir, "vocab.json")))
    logp, blank = emissions(x, phone_dir)

    asr = pipeline("automatic-speech-recognition", model=whisper_dir, device=DEV)
    chunks = asr({"raw": x, "sampling_rate": SR}, return_timestamps="word", chunk_length_s=30, stride_length_s=5, batch_size=4,
                 generate_kwargs={"language": "en", "task": "transcribe"})["chunks"]
    emit({"progress": 0.95})
    heard = [re.sub(r"[^a-z']", "", c["text"].lower()) for c in chunks]
    flat = [(i, k, w) for i, l in enumerate(lines) for k, w in enumerate(l)]
    hit = set()
    for a, b, n in difflib.SequenceMatcher(None, [w for *_, w in flat], heard, autojunk=False).get_matching_blocks():
        for j in range(n): hit.add(flat[a + j][:2])
    count = [sum((i, k) in hit for k in range(len(l))) for i, l in enumerate(lines)]
    sure = [i for i, l in enumerate(lines) if count[i] >= 3 and count[i] >= 0.5 * len(l)]
    if len(sure) < 3:
        emit({"error": "Il testo non corrisponde alla voce di questo brano."}); return

    def token(p):
        b = re.sub(r"\d", "", p)
        return vocab.get(IPA[b + "0" if b in ("AH", "ER") and p.endswith("0") else b])

    def align(first, last):
        seq, own = [], []
        for i in range(first, last + 1):
            for k, w in enumerate(lines[i]):
                for p in lookup(lex, w) or []:
                    t = token(p)
                    if t is not None: seq.append(t); own.append((i, k))
        al, sc = TF.forced_align(logp[None], torch.tensor([seq]), blank=blank)
        words = {}
        for s, o in zip(TF.merge_tokens(al[0], sc[0].exp(), blank=blank), own):
            a = words.setdefault(o, [s.start * HOP / SR, 0, []])
            a[1] = s.end * HOP / SR; a[2].append(float(s.score))
        return words

    # le righe subito prima e dopo quelle sicure (Whisper può averle mancate) restano solo se la voce le sostiene
    def english(i): return bool(lines[i]) and sum(lookup(lex, w) is not None for w in lines[i]) >= 0.7 * len(lines[i])
    first, last = sure[0], sure[-1]
    lo, hi = first, last
    while lo > 0 and first - lo < 3 and english(lo - 1): lo -= 1
    while hi < len(lines) - 1 and hi - last < 3 and english(hi + 1): hi += 1
    def score(words, i):
        v = [q for (l, _), a in words.items() if l == i for q in a[2]]
        return sum(v) / len(v) if v else 0
    def near(words, i):
        """Quota di parole che Whisper ha sentito uguali nello stesso punto (i ritornelli uguali non confondono)."""
        ks = [k for k in range(len(lines[i])) if (i, k) in words]
        ok = sum(any(h == lines[i][k] and abs(c["timestamp"][0] - words[(i, k)][0]) < 0.7 for h, c in zip(heard, chunks)) for k in ks)
        return ok / len(ks) if ks else 0
    # se il file contiene solo una parte della canzone, le righe che non ci sono si tolgono dai due estremi
    while True:
        words = align(lo, hi)
        weak = [i for i in (lo, hi) if near(words, i) < 0.4 and score(words, i) < 0.25]
        if not weak: break
        if lo in weak: lo += 1
        if hi in weak and hi > lo: hi -= 1
        if hi - lo < 2: emit({"error": "Il testo non corrisponde alla voce di questo brano."}); return

    out = [None] * len(lines)
    for i in range(lo, hi + 1):
        ks = [k for k in range(len(lines[i])) if (i, k) in words]
        if not ks: continue
        # conferma da Whisper, oppure modello a fonemi sicuro da solo; altrimenti meglio nessun audio che quello sbagliato
        if near(words, i) < 0.4 and score(words, i) < 0.15: continue
        out[i] = [[round(words[(i, k)][0], 2), round(words[(i, k)][1], 2)] if (i, k) in words else None for k in range(len(lines[i]))]
    emit({"lines": out})

try: main()
except Exception as e:
    emit({"error": str(e)[:300]}); sys.exit(1)
