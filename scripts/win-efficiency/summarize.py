#!/usr/bin/env python3
"""Reads run.sh's logs in a folder and prints tables (Markdown), plus results.tsv there.
Per setting: seconds until word cards and phrase cards settled, prompt tokens read, ms per
prompt token and per written token, load time, peak memory, and how many cards differ from
base. Then card by card (what each card read), the eyes nobody clicked, the second selections
and the trace's lines. Timing lines are EmbeddedModel's (LONGYAN_TIMING=1); the "card",
"eye", "second", "policy" and "trace" lines are BridgeCheck's."""
import glob, json, os, re, sys

folder = sys.argv[1]

PICK = re.compile(r"^timing: pick, prompt (\d+) tok \((\d+) new\) (\d+) ms, (\d+) numbers, (\d+) ms")
WRITE = re.compile(r"^timing: prompt (\d+) tok \((\d+) new(?:, hybrid)?\) (\d+) ms, answer (\d+) tok (\d+) ms")
PRIMED = re.compile(r"^timing: primed (\d+) tokens, (\d+) ms")
STOPPED = re.compile(r"^timing: stopped (.*?), (\d+) tokens in")
CARD = re.compile(r"^(card|second) (\d+): first (?:([\d.]+) s|never), settled (?:([\d.]+) s|not in [^,]*?)(?: after the close)?, (word|phrase|hint|no card)")

def cards(path):
    out = []
    try:
        for line in open(path, encoding="utf-8", errors="replace"):
            try: e = json.loads(line)
            except ValueError: continue
            if isinstance(e, dict): e.pop("id", None)
            out.append(json.dumps(e, ensure_ascii=False, sort_keys=True))
    except OSError: pass
    return out

def lines(name):
    return open(os.path.join(folder, name + "-log.txt"), encoding="utf-8", errors="replace").read().replace("\r", "").split("\n")

def request(line):
    """(new tokens, prompt tokens, ms reading, total ms, kind) for a request's timing line, or None."""
    if m := PICK.match(line):
        return int(m[2]), int(m[1]), float(m[3]), float(m[5]), "pick"
    if m := WRITE.match(line):
        return int(m[2]), int(m[1]), float(m[3]), float(m[3]) + float(m[5]), "write"
    return None

def read(name):
    ls = lines(name)
    log = "\n".join(ls)
    r = {"name": name, "settings": (re.findall(r"^settings: (.*)$", log, re.M) or [""])[-1]}
    settled = re.findall(r"^card (\d+): first [\d.]+ s, settled ([\d.]+) s, (word|phrase)", log, re.M)
    r["unsettled"] = len(re.findall(r"^(?:card|second) \d+: .*(?:not in|never)", log, re.M))
    r["word_s"] = [float(s) for _, s, k in settled if k == "word"]
    r["phrase_s"] = [float(s) for _, s, k in settled if k == "phrase"]
    picks = [(int(a), int(b), float(c), int(d), float(e)) for a, b, c, d, e in
             re.findall(r"timing: pick, prompt (\d+) tok \((\d+) new\) (\d+) ms, (\d+) numbers, (\d+) ms", log)]
    writes = [(int(a), int(b), float(c), int(d), float(e)) for a, b, c, d, e in
              re.findall(r"timing: prompt (\d+) tok \((\d+) new(?:, hybrid)?\) (\d+) ms, answer (\d+) tok (\d+) ms", log)]
    reads = picks + writes
    r["requests"] = len(reads)
    r["stopped"] = sum(1 for l in ls if STOPPED.match(l))
    r["new_tokens"] = sum(x[1] for x in reads)
    r["read_ms"] = sum(x[2] for x in reads)
    r["out_tokens"] = sum(x[3] for x in writes)
    r["out_ms"] = sum(x[4] for x in writes)
    r["loads"] = [float(x) for x in re.findall(r"timing: load (\d+) ms", log)]
    r["primed"] = [(int(a), float(b)) for a, b in re.findall(r"timing: primed (\d+) tokens, (\d+) ms", log)]
    r["snapshots"] = len(re.findall(r"^snapshot: ", log, re.M))
    r["snapshot_hits"] = len(re.findall(r"^snapshot hit", log, re.M))
    r["peak"] = (re.findall(r"peak memory: (\d+) MB", log) or ["?"])[-1]
    r["memory"] = re.findall(r"^memory (.*)$", log, re.M)
    r["threads"] = (re.findall(r"threads (\d+/\d+)", log) or ["?"])[0]
    r["low"] = "yes" if re.search(r"^timing: model threads below normal priority", log, re.M) else "no"
    r["policy"] = (re.findall(r"^policy: (.*)$", log, re.M) or [""])[0]
    r["cpu"] = (re.findall(r"llama.cpp CPU backend: (\S+) .* on (.*?)\s*$", log, re.M) or [("?", "?")])[0]
    r["failed"] = len(re.findall(r"prompt too long|decode failed|couldn't", log))
    r["cards"] = cards(os.path.join(folder, name + ".txt"))
    r["lines"] = ls
    return r

def per_card(r):
    """Each card's requests: the timing lines since the last card, eye or second line."""
    out, reqs, primed, stops = [], [], 0, 0
    for l in r["lines"]:
        if q := request(l): reqs.append(q); continue
        if m := PRIMED.match(l): primed += int(m[1]); continue
        if STOPPED.match(l): stops += 1; continue
        if m := CARD.match(l):
            out.append({"label": m[1], "n": int(m[2]), "first": m[3], "settled": m[4], "kind": m[5], "reqs": reqs,
                        "primed": primed, "stops": stops, "text": l.split(", ", 2)[-1][:60]})
            reqs, primed, stops = [], 0, 0
        elif m := re.match(r"^eye (\d+): gone", l):
            out.append({"label": "eye", "n": int(m[1]), "first": None, "settled": "-", "kind": "", "reqs": reqs,
                        "primed": primed, "stops": stops, "text": "eye not clicked"})
            reqs, primed, stops = [], 0, 0
        elif re.match(r"^(eye \d+: shown|second \d+: closed|second \d+: (card|eye))", l):
            if reqs or primed or stops: out.append({"label": "between", "n": 0, "reqs": reqs, "primed": primed, "stops": stops})
            reqs, primed, stops = [], 0, 0
    return out

names = sorted(os.path.basename(p)[:-8] for p in glob.glob(os.path.join(folder, "*-log.txt")))
names = [n for n in ["base", "base-again", "base-warm"] if n in names] + [n for n in names if not n.startswith("base")]
runs = [read(n) for n in names]
base = next((r for r in runs if r["name"] == "base"), None)
s = lambda v: f"{sum(v):.1f}" if v else "-"
rows = []
for r in runs:
    per_read = r["read_ms"] / r["new_tokens"] if r["new_tokens"] else 0
    per_out = r["out_ms"] / r["out_tokens"] if r["out_tokens"] else 0
    differ = "-" if not base or len(base["cards"]) != len(r["cards"]) else str(sum(a != b for a, b in zip(base["cards"], r["cards"])))
    rows.append([r["name"], r["threads"], r["low"], s(r["word_s"]), s(r["phrase_s"]), str(r["requests"]), str(r["stopped"]), str(r["new_tokens"]),
                 str(sum(p for p, _ in r["primed"])), f"{per_read:.1f}", f"{per_out:.0f}", "/".join(f"{x:.0f}" for x in r["loads"]) or "-",
                 f"{r['snapshots']}/{r['snapshot_hits']}", r["peak"], differ, str(r["unsettled"] + r["failed"])])
head = ["setting", "threads", "low priority", "word cards s", "phrase cards s", "requests", "stopped", "prompt tokens read", "tokens primed",
        "ms/prompt token", "ms/written token", "load ms", "states saved/hit", "peak MB", "cards unlike base", "problems"]
if runs: print(f"CPU: {runs[0]['cpu'][1]} ({runs[0]['cpu'][0]})\n")
if runs and runs[0]["policy"]: print(f"Policy: {runs[0]['policy']}\n")
print("| " + " | ".join(head) + " |"); print("|" + "---|" * len(head))
for row in rows: print("| " + " | ".join(row) + " |")

# Card by card: new tokens read (and prompt size) per request, before each card settled.
for r in runs:
    if r["name"] not in ("base", "base-warm", "as-before", "eye", "cancel", "trace"): continue
    pc = per_card(r)
    if not pc: continue
    print(f"\n### {r['name']}, card by card\n")
    print("| line | card | requests: new/prompt tokens | stopped | primed before | first s | settled s |")
    print("|---|---|---|---|---|---|---|")
    for c in pc:
        reqs = ", ".join(f"{q[0]}/{q[1]}" for q in c["reqs"]) or "none"
        if c["label"] == "between":
            print(f"| (between) | | {reqs} | {c['stops']} | {c['primed']} | | |"); continue
        print(f"| {c['label']} {c['n']} | {c['text']} | {reqs} | {c['stops']} | {c['primed']} | {c['first'] or 'never'} | {c['settled'] or 'not settled'} |")

# Eyes nobody clicked: the requests made between "eye N: shown" and "eye N: gone".
for r in runs:
    blocks, cur = [], None
    for l in r["lines"]:
        if m := re.match(r"^eye (\d+): shown(.*)$", l): cur = {"n": m[1], "how": m[2].strip(", "), "reqs": [], "primed": 0, "stops": 0, "loads": 0}; continue
        if cur is None: continue
        if re.match(r"^eye \d+: gone", l): blocks.append(cur); cur = None; continue
        if q := request(l): cur["reqs"].append(q)
        elif m := PRIMED.match(l): cur["primed"] += int(m[1])
        elif STOPPED.match(l): cur["stops"] += 1
        elif l.startswith("timing: load"): cur["loads"] += 1
    if not blocks: continue
    print(f"\n### {r['name']}: eyes not clicked\n")
    for b in blocks:
        print(f"- line {b['n']} ({b['how']}): {len(b['reqs'])} requests finished ({sum(q[0] for q in b['reqs'])} new tokens), "
              f"{b['stops']} stopped part way; model loads {b['loads']}; tokens primed {b['primed']}")

# Second selections: what ran after the first card closed, and the second card's own work.
for r in runs:
    blocks, cur = [], None
    for l in r["lines"]:
        if m := re.match(r"^second (\d+): (card|eye) .*$", l): cur = {"n": m[1], "start": l, "before": [], "after": [], "stops": [], "closed": False}; continue
        if cur is None: continue
        if re.match(r"^second \d+: closed", l): cur["closed"] = True; cur["closeline"] = l; continue
        if m := CARD.match(l):
            if m[1] == "second": cur["result"] = l; cur["settled"] = m[4]; blocks.append(cur); cur = None
            continue
        if q := request(l): (cur["after"] if cur["closed"] else cur["before"]).append(q)
        elif STOPPED.match(l): cur["stops"].append(l)
    if not blocks: continue
    print(f"\n### {r['name']}: a second selection while the first is reading\n")
    for b in blocks:
        own = sum(q[3] for q in b["after"]) / 1000
        wait = f"{float(b['settled']) - own:.1f} s" if b["settled"] else "?"
        print(f"- {b['start']}")
        print(f"  - before the close: {len(b['before'])} requests finished ({', '.join(f'{q[0]}/{q[1]}' for q in b['before']) or 'none'}); {b.get('closeline', '')}")
        print(f"  - stops: {'; '.join(b['stops']) or 'none'}")
        print(f"  - after the close: {len(b['after'])} requests ({', '.join(f'{q[0]}/{q[1]} {q[3]:.0f} ms' for q in b['after']) or 'none'})")
        print(f"  - {b['result']}")
        print(f"  - settled minus its own requests (the wait before its work): {wait}")

# The trace's lines, and whether any holds text from the lookups.
for r in runs:
    tl = [l for l in r["lines"] if l.startswith("trace ")]
    if not tl: continue
    han = [l for l in tl if re.search(r"[㐀-鿿豈-﫿]", l)]
    leaked = [l for l in tl if any(w in l for w in ("hello", "world"))]
    print(f"\n### {r['name']}: the trace's lines\n")
    print("```")
    for l in tl: print(l)
    print("```")
    print(f"\n{len(tl)} lines; with a Chinese character: {len(han)}; with the English lookup's words: {len(leaked)}")

for r in runs:
    if r["memory"]:
        print(f"\n{r['name']} ({r['settings']}):")
        for m in r["memory"]: print("- " + m)
        print("- loads: " + ", ".join(f"{x:.0f} ms" for x in r["loads"]) + "; cards settled: " + ", ".join(f"{x:.1f} s" for x in r["word_s"] + r["phrase_s"]))
with open(os.path.join(folder, "results.tsv"), "w", encoding="utf-8", newline="\n") as f:
    f.write("\t".join(head) + "\n")
    for row in rows: f.write("\t".join(row) + "\n")
