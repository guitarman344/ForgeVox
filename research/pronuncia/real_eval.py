"""Rigiudica le prove vere salvate dall'app (Pronuncia/registrazioni) con l'aiutante, per tarare la fusione.
Uso: python real_eval.py <pron_judge.py> <cmudict.dict> > uscita.jsonl"""
import glob, json, os, re, subprocess, sys
d = os.path.expanduser("~/Library/Application Support/ForgeVox/Pronuncia/registrazioni")
reqs = []
for j in sorted(glob.glob(os.path.join(d, "*.json"))):
    e = json.load(open(j))
    ws = e["report"]["words"]
    heard = {str(i): w.get("heard") for i, w in enumerate(ws) if w["grade"] in ("wrong", "missed") or (w.get("heard") and w["heard"] != w["word"]["key"])}
    reqs.append({"id": os.path.basename(j), "wav": os.path.join(d, e["file"]), "words": [w["word"]["key"] for w in ws], "heard": heard,
                 "_exp": e["expected"], "_heardText": e["heard"], "_sung": e["sung"], "_grades": [w["grade"] for w in ws]})
p = subprocess.run([sys.executable, sys.argv[1], sys.argv[2]], input="\n".join(json.dumps(r) for r in reqs) + "\n", capture_output=True, text=True)
by = {r["id"]: r for r in reqs}
for line in p.stdout.splitlines():
    o = json.loads(line)
    if "ready" in o: continue
    r = by[o["id"]]
    print(json.dumps({**o, "exp": r["_exp"], "heardText": r["_heardText"], "sung": r["_sung"], "words": r["words"], "grades": r["_grades"], "heard": r["heard"]}, ensure_ascii=False))
