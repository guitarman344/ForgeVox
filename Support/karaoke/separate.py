"""Aiutante di ForgeVox: separa voce e base da un file audio con Hybrid Demucs (pesi di torchaudio).
Uso: python separate.py <pesi.pt> <ingresso.wav 44,1 kHz stereo 16 bit> <cartella_uscita>
Scrive voce.wav e base.wav. Su stdout una riga JSON per aggiornamento: {"progress": 0..1} e alla fine {"done": true, ...}.
Lavora solo in locale, sul file passato."""
import json, os, sys, time

def emit(o):
    sys.stdout.write(json.dumps(o, ensure_ascii=False) + "\n"); sys.stdout.flush()

try:
    import numpy as np, torch
    from scipy.io import wavfile
    from torchaudio.models import hdemucs_high
except Exception as e:
    emit({"error": f"Librerie Python mancanti: {e}"}); sys.exit(1)

weights, src, outdir = sys.argv[1], sys.argv[2], sys.argv[3]
SOURCES = ["drums", "bass", "other", "vocals"]
SR = 44100
try:
    t0 = time.time()
    sr, x = wavfile.read(src)
    if sr != SR: raise ValueError(f"frequenza {sr}, attesa {SR}")
    x = x.astype(np.float32) / (32768.0 if x.dtype == np.int16 else 1.0)
    if x.ndim == 1: x = np.stack([x, x], 1)
    mix = torch.from_numpy(x.T.copy())                       # (2, campioni)
    model = hdemucs_high(sources=SOURCES)
    model.load_state_dict(torch.load(weights, map_location="cpu", weights_only=True))
    model.eval()
    dev = "cpu"
    if os.environ.get("FORGEVOX_SEP_DEVICE", "auto") != "cpu" and torch.backends.mps.is_available(): dev = "mps"

    def run(device):
        m = model.to(device)
        ref = mix.mean(0)
        mx = ((mix - ref.mean()) / (ref.std() + 1e-8)).to(device)
        seg, overlap = int(SR * 10), int(SR * 1)
        n = mx.shape[1]
        out = torch.zeros(len(SOURCES), 2, n)
        weight = torch.zeros(n)
        start = 0
        while start < n:
            end = min(n, start + seg)
            chunk = mx[:, start:end]
            if chunk.shape[1] < SR:                           # coda troppo corta per il modello: la allunga con silenzio
                chunk = torch.nn.functional.pad(chunk, (0, SR - chunk.shape[1]))
            with torch.no_grad():
                y = m(chunk.unsqueeze(0))[0].cpu()[:, :, : end - start]
            w = torch.ones(end - start)
            f = min(overlap, end - start)
            ramp = torch.linspace(0, 1, f)
            if start > 0: w[:f] = ramp
            if end < n: w[-f:] = torch.minimum(w[-f:], ramp.flip(0))
            out[:, :, start:end] += y * w
            weight[start:end] += w
            emit({"progress": round(end / n, 3)})
            if end == n: break
            start = end - overlap
        out = out / weight.clamp(min=1e-4)
        return out * ref.std() + ref.mean()

    try:
        est = run(dev)
    except Exception as e:
        if dev == "cpu": raise
        emit({"note": f"GPU non utilizzabile ({str(e)[:80]}), continuo con il processore"})
        dev = "cpu"; est = run("cpu")

    vocals = est[3]
    backing = est[0] + est[1] + est[2]
    os.makedirs(outdir, exist_ok=True)
    def save(name, t):
        a = t.clamp(-1, 1).numpy().T
        wavfile.write(os.path.join(outdir, name), SR, (a * 32767).astype(np.int16))
    save("voce.wav", vocals); save("base.wav", backing)
    emit({"done": True, "device": dev, "seconds": round(time.time() - t0, 1), "duration": round(mix.shape[1] / SR, 1)})
except Exception as e:
    emit({"error": str(e)[:300]}); sys.exit(1)
