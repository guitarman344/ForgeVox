"""Varianti "all'italiana" di una parola inglese: applica al suo fonetico gli scambi tipici
(TH→T/S/F/D, H caduta, I breve↔lunga, /æ/→/ɛ/, consonante finale caduta…) e cerca nel dizionario
le parole vere che ne risultano. Serve al giudizio per ipotesi: "ha detto think o sink?"."""
import re

VOWELS = {"AA","AE","AH","AO","AW","AY","EH","ER","EY","IH","IY","OW","OY","UH","UW"}

def load(path):
    lex, rev = {}, {}
    for line in open(path, encoding="utf-8"):
        line = line.split("#")[0].strip()
        if not line: continue
        w, *ph = line.split()
        w = re.sub(r"\(\d+\)$", "", w)
        ph = tuple(re.sub(r"\d", "", p) for p in ph)
        lex.setdefault(w, []).append(ph)
        rev.setdefault(ph, []).append(w)
    return lex, rev

def transforms(ph):
    """Genera (tipo, fonemi modificati)."""
    ph = list(ph)
    for i, p in enumerate(ph):
        def sub(q): return tuple(ph[:i] + [q] + ph[i+1:])
        if p == "TH":
            for q in ("T", "S", "F"): yield "th", sub(q)
        if p == "DH":
            for q in ("D", "Z"): yield "th", sub(q)
        if p == "HH": yield "h", tuple(ph[:i] + ph[i+1:])
        if p == "IH": yield "shortLong", sub("IY")
        if p == "IY": yield "shortLong", sub("IH")
        if p == "UH": yield "shortLong", sub("UW")
        if p == "UW": yield "shortLong", sub("UH")
        if p == "AE":
            yield "ae", sub("EH")
        if p == "AH":
            for q in ("AA", "AO", "UW", "UH"): yield "strut", sub(q)
        if p == "Z" and i == len(ph) - 1: yield "voicing", sub("S")
        if p == "NG" and i == len(ph) - 1: yield "ng", tuple(ph + ["G"])
    if ph and ph[-1] not in VOWELS:
        yield "finalConsonant", tuple(ph[:-1])
        yield "addedVowel", tuple(ph + ["AH"])
        if len(ph) >= 2 and ph[-2] not in VOWELS: yield "finalConsonant", tuple(ph[:-2] + ph[-1:])

def confusables(word, lex, rev, cap=6):
    """[(parola, tipo)] — parole vere del dizionario che suonano come l'errore."""
    out = {}
    for ph in lex.get(word, []):
        for kind, q in transforms(ph):
            for w in rev.get(q, []):
                if w != word and w.isalpha() and len(w) <= len(word) + 2 and w not in out:
                    out[w] = kind
    # prima le più corte (di solito le più comuni)
    return sorted(out.items(), key=lambda kv: (len(kv[0]), kv[0]))[:cap]
