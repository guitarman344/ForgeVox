"""Corpus di prova per il motore di pronuncia: ogni frase è letta giusta e con un errore tipico italiano
(parola sostituita da quella che un italiano finirebbe per dire). Voci sintetiche di macOS, tre condizioni:
parlato, "cantato" (rallentato, vocali lunghe) e cantato con musica sotto.
Uso: python make_corpus.py <cartella_uscita>
"""
import json, os, subprocess, sys
import numpy as np, soundfile as sf

# (frase attesa, parola bersaglio, parola detta al suo posto, tipo di errore)
PAIRS = [
    ("I think of you tonight", "think", "sink", "th"),
    ("three birds are in the sky", "three", "tree", "th"),
    ("thank you for the night", "thank", "tank", "th"),
    ("then we go away", "then", "den", "th"),
    ("they are gone again", "they", "day", "th"),
    ("my heart is on the line", "heart", "art", "h"),
    ("hold my hand again", "hold", "old", "h"),
    ("I hate the rain", "hate", "ate", "h"),
    ("we sail on a ship tonight", "ship", "sheep", "shortLong"),
    ("I live for you", "live", "leave", "shortLong"),
    ("fill my cup again", "fill", "feel", "shortLong"),
    ("you are full of love", "full", "fool", "shortLong"),
    ("it was a bad dream", "bad", "bed", "ae"),
    ("the man is gone", "man", "men", "ae"),
    ("I walked away from you", "walked", "walk", "finalConsonant"),
    ("it is cold tonight", "cold", "coal", "finalConsonant"),
]
VOICES = ["Samantha", "Daniel"]
SR = 16000

def run(*a): subprocess.run(a, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def music(n, seed):
    """Base originale sintetica: accordi, basso, cassa e charleston a 100 BPM."""
    rng = np.random.default_rng(seed)
    t = np.arange(n) / SR
    out = np.zeros(n)
    chords = [[57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]]
    beat = 0.6
    for i in range(int(t[-1] / (beat * 4)) + 1):
        seg = (t >= i * beat * 4) & (t < (i + 1) * beat * 4)
        ch = chords[i % 4]
        for m in ch:
            f = 440 * 2 ** ((m - 69) / 12)
            for h in (1, 2, 3):
                out[seg] += 0.12 / h * np.sin(2 * np.pi * f * h * t[seg])
        fb = 440 * 2 ** ((ch[0] - 24 - 69) / 12)
        out[seg] += 0.25 * np.sin(2 * np.pi * fb * t[seg])
    for k in range(int(t[-1] / beat) + 1):
        s = int(k * beat * SR)
        e = min(n, s + int(0.12 * SR)); tt = np.arange(e - s) / SR
        out[s:e] += 0.6 * np.exp(-tt / 0.03) * np.sin(2 * np.pi * (120 * np.exp(-tt / 0.02) + 45) * tt)
        s2 = int((k + 0.5) * beat * SR); e2 = min(n, s2 + int(0.04 * SR))
        if s2 < n: out[s2:e2] += 0.15 * rng.standard_normal(e2 - s2) * np.exp(-np.arange(e2 - s2) / SR / 0.01)
    return out

def main(outdir):
    os.makedirs(outdir, exist_ok=True)
    manifest = []
    for vi, v in enumerate(VOICES):
        for pi, (line, target, wrong, kind) in enumerate(PAIRS):
            for reading, text in (("ok", line), ("err", " ".join(wrong if w == target else w for w in line.split()))):
                stem = f"{v[:3].lower()}_{pi:02d}_{reading}"
                aiff = os.path.join(outdir, stem + ".aiff")
                run("say", "-v", v, "-o", aiff, text)
                clean = os.path.join(outdir, stem + "_parlato.wav")
                run("ffmpeg", "-y", "-i", aiff, "-ar", str(SR), "-ac", "1", clean)
                sung = os.path.join(outdir, stem + "_cantato.wav")
                run("ffmpeg", "-y", "-i", aiff, "-filter:a", "atempo=0.55", "-ar", str(SR), "-ac", "1", sung)
                os.remove(aiff)
                x, _ = sf.read(sung)
                m = music(len(x), seed=pi * 7 + vi)
                # voce 6 dB sopra la musica (RMS)
                g = np.sqrt(np.mean(x ** 2) + 1e-12) / (np.sqrt(np.mean(m ** 2)) + 1e-12) / 2
                y = x + g * m
                y = y / max(1.0, np.max(np.abs(y)) / 0.95)
                mixed = os.path.join(outdir, stem + "_musica.wav")
                sf.write(mixed, y, SR)
                for cond, path in (("parlato", clean), ("cantato", sung), ("musica", mixed)):
                    manifest.append({"id": f"{stem}_{cond}", "file": os.path.basename(path), "expected": line,
                                     "spoken": text, "target": target, "wrong": wrong, "kind": kind,
                                     "reading": reading, "voice": v, "cond": cond})
    json.dump(manifest, open(os.path.join(outdir, "manifest.json"), "w"), indent=1)
    print(len(manifest), "file")

if __name__ == "__main__":
    main(sys.argv[1])
