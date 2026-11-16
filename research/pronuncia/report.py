"""Confronto dei motori sul corpus. Per ogni motore e condizione:
- trovati: letture con l'errore in cui la parola bersaglio viene segnalata
- tipo giusto: fra quelle, quante con il tipo di errore corretto
- falsi (bersaglio): letture GIUSTE in cui la parola bersaglio viene segnalata lo stesso
- falsi (altre parole): parole non bersaglio segnalate, su tutte le letture
Uso: python report.py <cartella_corpus>"""
import json, os, sys
corpus = sys.argv[1]
man = {m["id"]: m for m in json.load(open(os.path.join(corpus, "manifest.json")))}
CONDS = ["parlato", "cantato", "musica"]

def table(name, rows):
    print(f"\n{name}")
    print(f"  {'condizione':10} {'trovati':>9} {'tipo giusto':>12} {'falsi bersaglio':>16} {'falsi altre parole':>19}")
    for c in CONDS + ["tutte"]:
        r = [x for x in rows if c == "tutte" or x["cond"] == c]
        err = [x for x in r if x["reading"] == "err"]; ok = [x for x in r if x["reading"] == "ok"]
        found = [x for x in err if x["flag"]]
        kind = [x for x in found if x["kind_ok"]]
        fa = [x for x in ok if x["flag"]]
        on = sum(x["others_flag"] for x in r); od = sum(x["others_n"] for x in r)
        pct = lambda a, b: f"{100*a/b:3.0f}% ({a}/{b})" if b else "   –"
        print(f"  {c:10} {pct(len(found), len(err)):>9} {pct(len(kind), len(found)):>12} {pct(len(fa), len(ok)):>16} {pct(on, od):>19}")

def open_rows(path):
    rows = []
    for r in json.load(open(path)):
        m = man[r["id"]]
        tw = [w for w in r["words"] if w["key"] == m["target"]]
        others = [w for w in r["words"] if w["key"] != m["target"]]
        flag = bool(tw) and tw[0]["grade"] != "good"
        rows.append({"cond": m["cond"], "reading": m["reading"], "flag": flag,
                     "kind_ok": bool(tw) and m["kind"] in tw[0]["kinds"],
                     "others_flag": sum(w["grade"] != "good" for w in others), "others_n": len(others)})
    return rows

def hyp_rows(path, tau):
    rows = []
    for r in json.load(open(path)):
        m = man[r["id"]]
        tw = [w for w in r["words"] if w["word"] == m["target"]][0]
        others = [w for w in r["words"] if w["word"] != m["target"] and w["delta"] is not None]
        rows.append({"cond": m["cond"], "reading": m["reading"], "flag": tw["delta"] is not None and tw["delta"] > tau,
                     "kind_ok": tw["kind"] == m["kind"],
                     "others_flag": sum(w["delta"] > tau for w in others), "others_n": len(others)})
    return rows

p = os.path.join(corpus, "results.json")
if os.path.exists(p): table("A. Riconoscitore del Mac, trascrizione libera (motore attuale)", open_rows(p))
p = os.path.join(corpus, "results_whisper.json")
if os.path.exists(p): table("B. Whisper base, trascrizione libera", open_rows(p))
def hyp_prior_rows(path, lam, tau):
    rows = []
    for r in json.load(open(path)):
        m = man[r["id"]]
        def best(w):
            c = [(x["delta"] - lam * x["prior"], x["kind"]) for x in w.get("cands", [])]
            return max(c) if c else (None, None)
        tw = best([w for w in r["words"] if w["word"] == m["target"]][0])
        others = [best(w) for w in r["words"] if w["word"] != m["target"]]
        others = [o for o in others if o[0] is not None]
        rows.append({"cond": m["cond"], "reading": m["reading"], "flag": tw[0] is not None and tw[0] > tau, "kind_ok": tw[1] == m["kind"],
                     "others_flag": sum(o[0] > tau for o in others), "others_n": len(others)})
    return rows

p = os.path.join(corpus, "hyp_whisper.json")
if os.path.exists(p) and "cands" in json.load(open(p))[0]["words"][0]:
    for lam, tau in ((1.0, 0), (1.0, 2), (1.0, 4), (0.5, 0), (0.5, 2)):
        table(f"D. Whisper giudice con correzione della preferenza linguistica (λ={lam}, soglia {tau:+d})", hyp_prior_rows(p, lam, tau))
if os.path.exists(p):
    for tau in (-1, 0, 1, 2):
        table(f"C. Whisper base come giudice (ipotesi), soglia {tau:+d}", hyp_rows(p, tau))

p = os.path.join(corpus, "hyp_gop.json")
if os.path.exists(p):
    for tau in (0, 1, 2, 3):
        table(f"E. Giudice a fonemi (wav2vec2 CTC), soglia {tau:+d}", hyp_rows(p, tau))

p = os.path.join(corpus, "results_giudici.json")
if os.path.exists(p): table("G. Nell'app: riconoscitore del Mac + giudici suono per suono (motore nuovo, percorso completo)", open_rows(p))
