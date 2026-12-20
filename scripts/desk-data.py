#!/usr/bin/env python3
"""Writes site/desk-data.js and site/desk-open.js for the home page's hero (Safari and Messages
on black): each line on the desk as the app's cards show it, in the same shape as an entry of
window.LONGYAN.demo in site/data.js. Run after a release build:

    swift build -c release && python3 scripts/desk-data.py --cache /tmp/desk-raw

Each line is read by the app (`--site-json`), widened, given the hand translations in
scripts/desk-translations.tsv, and corrected with DESK_FIX, WORD_FIX and NOTE_FIX below, by
site-data.py's own code.

`--cache DIR` keeps the app's raw output in DIR and reuses it, so a change to the corrections
or translations doesn't mean reading every line again. `--out DIR` writes the two files there
instead of site/, to compare a rerun with what's live. `--merge` reads only the lines in NEW that
desk-data.js doesn't have yet and keeps the rest.

desk-open.js is what the first frame needs: every line's selection table and the opening's two
cards (土 in Messages, 成龙 in Safari). `--open-only` rewrites just that, from the desk-data.js
already there.
"""
import importlib.util
import json
import re
import os
import subprocess
import sys

SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(SP)
OUTDIR = os.path.join(ROOT, "site")
_spec = importlib.util.spec_from_file_location("site_data", os.path.join(ROOT, "scripts/site-data.py"))
sd = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sd)

NEW = [
    "周六有空吗？",
    "去新开的咖啡店吧，装修有点土，哈哈。",
    "九十年代风的咖啡店火了",
    "周末来打卡的年轻人，要排一个小时的队。",
    "黑板、旧电视，都是老板从老家找来的。",
    "老板的爸妈盼他成龙，他却开了家咖啡店。",
    "周末去哪儿看展",
    "一个人吃火锅，奇怪吗",
    "最好吃的生煎在哪儿",
    "首页", "美食", "展览", "咖啡", "旅行", "搜索", "热门",
]
# The names (林晓, 阿杰, 大林) are plain text on the page: a name's characters looked up one by
# one gave a confident wrong pick ("big", "dawn").

# Corrections where the app's pick is wrong for the sentence, as site-data.py's DEMO_FIX:
# word -> (sense number in its card's list, 1-based; meaning shown, or None for the sense's own
# short gloss; 0 for none ticked, with the meaning written out; "g" for a grammar word's summary).
# "word@start" limits it to the word at that character position.
DESK_FIX = {
    "去新开的咖啡店吧，装修有点土，哈哈。": {
        "开": (1, None),               # 新开的: newly "opened", not "to turn on"
        "的": ("g", "links a description: 新开的咖啡店, the newly opened café"),
        "吧": (1, "makes a suggestion: let's…"),  # was "bar"
        "装": (8, None),               # in 装修: "to adorn", not "to fix"
        "有": (1, None),               # in 有点: "to have", not "having"
    },
    "周末来打卡的年轻人，要排一个小时的队。": {
        "来": (1, None),               # 来打卡: "to come", not the stand-in verb
        "的@5": ("g", "links a description: 来打卡的年轻人, the young people who come to check in"),
        "的@16": ("g", "links a description: 一个小时的队, an hour's line"),
        "轻": (1, None),               # in 年轻人: "light", not "easy"
        "小": (1, None),               # in 小时: "small", not "few"
        "排": (1, "to line up (排…队, split here)"),
        "队": (0, "line; queue (排队, to line up, split here)"),
    },
    "九十年代风的咖啡店火了": {
        "的": ("g", "links a description: 九十年代风的咖啡店, a nineties-style café"),
        "火": (6, "hot (popular)"),    # 火了: has caught on; the sense's own wording
        "了": ("g", "change of state: has become popular"),  # 火了: they're popular now
        "年代": (1, "decade (九十年代: the nineties)"),  # was "a decade of a century"
        "九": (1, "nine (九十: ninety)"),   # was "9": read as part of 九十, not a digit
        "十": (1, "ten (九十: ninety)"),    # was "10"
    },
    "黑板、旧电视，都是老板从老家找来的。": {
        "老板": (1, "owner (of a shop)"),  # the café's owner; the sense is "boss; owner"
        "老@9": (1, None),             # in 老板: "old", not "of the past"
        "老@12": (1, None),            # in 老家: "old"
        "找": (3, None),               # "to find" in every card; a phrase row had "to try to find"
        "来": (2, "toward here (找来: to find and bring back)"),  # a direction complement, not "to come"
        "的": ("g", "with 是: stresses who brought them, and from where"),  # the 是…的 frame
        "是": (1, "were (with 的: says where they came from)"),  # was "adverb for emphatic assertion"
        "旧": (1, None),               # "old" in every phrase row too; one row had "worn"
    },
    "老板的爸妈盼他成龙，他却开了家咖啡店。": {
        "成龙": (2, None),             # the opening word: "to succeed in life", second after Jackie Chan (CONSTRUCT)
        "老板": (1, "owner (of a shop)"),
        "老": (1, None),               # in 老板: "old", not a title before a surname
        "板": (1, None),               # in 老板: "board", not a beat in music
        "龙": (1, None),               # in 成龙: "Chinese dragon", not "emperor"
        "开": (1, "to open (a business)"),  # was "to turn on"
    },
    "周末去哪儿看展": {
        "末": (2, None),               # in 周末: "end" (of the week), not "tip"
        "看": (1, None),               # 看展: "to see" an exhibition, not "to watch"
    },
    "一个人吃火锅，奇怪吗": {
        "火": (1, None),               # in 火锅: "fire", not "hot (popular)"
    },
    "最好吃的生煎在哪儿": {
        "最": (1, "most"),
        "的": ("g", "links a description: 最好吃的生煎, the tastiest shengjian"),
        "生煎": (1, None),             # its short gloss, from WORD_FIX
    },
    "美食": {
        "美": (1, None),               # was "USA"
        "美食": (2, "good food"),      # the nav item; was "culinary delicacy"
    },
    "旅行": {
        "旅行": (1, None),             # the nav label: "to travel", not "journey"
    },
    "热门": {
        "热门": (1, "popular; trending"),
        "热": (3, None),
        "门": (1, None),
    },
}
SENSE_FIX = {}
NOTE_FIX = {**sd.NOTE_FIX,
            # A Chinese example ends on a Chinese full stop.
            "土": ("A common casual put-down for clothes, music or taste that looks rural or old-fashioned: 这衣服太土了.",
                   "A common casual put-down for clothes, music or taste that seem rural or old-fashioned: 这衣服太土了。")}
# Cards built by hand for the hero, where the app's own pick isn't the one the page shows.
# The app reads 成龙 here as Jackie Chan; the opening shows the dragon sense picked, with Jackie
# Chan first in the list (the meaning an ordinary dictionary gives) and a note on the idiom.
CONSTRUCT = {
    "老板的爸妈盼他成龙，他却开了家咖啡店。": {
        "成龙": {"order": [3, 1, 2], "note": (2, "cultural_context",
            'Literally "to become a dragon". In China the dragon stands for power and good luck, not danger. '
            'Parents who push a child hard are said to 望子成龙, "hope the son becomes a dragon".')},
    },
}


def construct(d):
    for word, f in CONSTRUCT.get(d["sentence"], {}).items():
        senses = d["words"][word]
        d["words"][word] = senses = [senses[i - 1] for i in f["order"]]
        n, tag, text = f["note"]
        senses[n - 1].update(hasNote=True, note={"tag": tag, "text": text})
        for sn in senses:
            sn["keep"] = True  # desk.js leaves out a name's reading unless the sense says keep
        for c in d["cards"].values():
            if c["word"] == word:
                c["header"] = senses[n - 1]["syl"]


# A sense's own fields, before the fixes: (sentence, word, sense number) -> fields.
WORD_FIX = {
    # The app's short gloss was cut ("…filled with meat and…") and marked adj.
    ("最好吃的生煎在哪儿", "生煎", 1): {"pos": "n.", "short": "pan-fried pork bun"},
    # 找来's 来 is marked adj. ("hither"); it is a verb's complement.
    # Parts of speech the app had wrong for these.
    ("去新开的咖啡店吧，装修有点土，哈哈。", "有点", 1): {"pos": "adv."},   # was n.
    ("黑板、旧电视，都是老板从老家找来的。", "黑板", 1): {"pos": "n."},     # was adj.
    ("黑板、旧电视，都是老板从老家找来的。", "家", 1): {"pos": "n."},     # in 老家; was adv.
    ("最好吃的生煎在哪儿", "最", 1): {"pos": "adv.", "short": "most", "listed": "most; to the highest degree",
        "readable": "most; to the highest degree"},  # was v. "to the highest degree"
    ("黑板、旧电视，都是老板从老家找来的。", "来", 2): {"pos": "v.", "short": "toward here (after a verb)",
        "listed": "(after a verb) toward here, as in 回来", "readable": "(after a verb) toward here, as in 回来"},
    # 是's rows in the dictionary's own shorthand; the same meanings in plain words.
    ("黑板、旧电视，都是老板从老家找来的。", "是", 1): {"listed": "to be", "readable": "to be"},
    ("黑板、旧电视，都是老板从老家找来的。", "是", 4): {"pos": "adv.", "short": "used for emphasis",
        "listed": "used for emphasis", "readable": "used for emphasis"},
}


def written(d):
    """The hand translations from scripts/desk-translations.tsv, in place of the app's (see
    site-data.py's written()). Stops if a phrase has none."""
    rows = {}
    with open(os.path.join(SP, "desk-translations.tsv"), encoding="utf-8") as f:
        for line in f:
            if line.strip() and not line.startswith("#"):
                s, k, text, tr = line.rstrip("\n").split("\t")
                rows[(s, k)] = (text, tr)
    missing = []
    for k, p in d["phrases"].items():
        text, tr = rows.get((d["sentence"], k), (None, None))
        if text != p["text"]:
            missing.append(f"{d['sentence']}\t{k}\t{p['text']}\t{p['translation']}")
        p["translation"] = tr
    return missing


def read(s, cache):
    path = os.path.join(cache, f"{s}.json") if cache else None
    if path and os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    r = subprocess.run([sd.BIN, "--site-json", s], capture_output=True, text=True, cwd=ROOT)
    d = json.loads(r.stdout)
    if path:
        with open(path, "w", encoding="utf-8") as f:
            json.dump(d, f, ensure_ascii=False)
    return d


# The hero opens on this selection, with its card (desk.js).
OPENINGS = [("去新开的咖啡店吧，装修有点土，哈哈。", "13-14"), ("老板的爸妈盼他成龙，他却开了家咖啡店。", "7-9")]


def write_open(out, outdir):
    """desk-open.js: what the first frame and the opening need, so they never wait for desk-data.js.
    Every sentence's tokens and selection table (a selection snaps and its eye shows at once),
    which spans have a card, and the two opening cards with their senses. The rest (every other
    card, the phrases) is in desk-data.js, loaded async; a lookup made before it lands opens when
    it does."""
    lite = {}
    for s, d in out.items():
        lite[s] = {"sentence": s, "partial": True, "tokens": d["tokens"], "selections": d["selections"],
                   "kw": sorted(d["cards"]), "kp": sorted(d["phrases"]), "cards": {}, "words": {}, "phrases": {}}
    for s, k in OPENINGS:
        c = out[s]["cards"][k]
        lite[s]["cards"][k] = c
        lite[s]["words"][c["word"]] = out[s]["words"][c["word"]]
    path = os.path.join(outdir, "desk-open.js")
    with open(path, "w", encoding="utf-8") as f:
        f.write("// The opening's two cards (土 in Messages, 成龙 in Safari) and every line's selection table,\n")
        f.write("// cut from desk-data.js, so the first frame never waits for the full file. Not edited by hand.\n")
        f.write("window.LONGYAN_DESK_OPEN = " + json.dumps(lite, ensure_ascii=False, separators=(",", ":")) + ";\n")
    print("wrote", path + ":", os.path.getsize(path), "bytes")


def main():
    outdir = sys.argv[sys.argv.index("--out") + 1] if "--out" in sys.argv else OUTDIR
    if "--open-only" in sys.argv:
        with open(os.path.join(outdir, "desk-data.js"), encoding="utf-8") as f:
            src = f.read()
        write_open(json.loads(src[src.index("{"):src.rstrip().rindex(";")]), outdir)
        return
    cache = None
    if "--cache" in sys.argv:
        cache = sys.argv[sys.argv.index("--cache") + 1]
        os.makedirs(cache, exist_ok=True)
    keep = {}
    if "--merge" in sys.argv:
        # Only the lines not already in desk-data.js are read; the rest are kept as they are,
        # and lines no longer in NEW are dropped.
        with open(os.path.join(outdir, "desk-data.js"), encoding="utf-8") as f:
            src = f.read()
        keep = {k: v for k, v in json.loads(src[src.index("{"):src.rstrip().rindex(";")]).items() if k in NEW}
    new, missing = [], []
    for s in NEW:
        if s in keep:
            continue
        d = read(s, cache)
        construct(d)
        for (sent, word, n), f in WORD_FIX.items():
            if sent == s:
                d["words"][word][n - 1].update(f)
        sd.widen(d)
        missing += written(d)
        new.append(d)
    if missing:
        sys.exit("scripts/desk-translations.tsv has no translation for these (the app's own shown):\n" + "\n".join(missing))
    # site-data.py's fix() gives a grammar word's summary to every copy of the word in the
    # sentence, ignoring "@start"; those are done here instead, for the one at that position.
    at_g = {s: {k: v for k, v in f.items() if "@" in k and v[0] == "g"} for s, f in DESK_FIX.items()}
    plain = {s: {k: v for k, v in f.items() if k not in at_g[s]} for s, f in DESK_FIX.items()}
    sd.DEMO_FIX, sd.SENSE_FIX, sd.NOTE_FIX, sd.PAGE_FIX = plain, SENSE_FIX, NOTE_FIX, {}
    sd.fix({"demo": new, "page": []})
    for d in new:
        for key, (_, meaning) in at_g.get(d["sentence"], {}).items():
            word, _, at = key.partition("@")
            at, hit = int(at), 0
            for k, c in d["cards"].items():
                if c["word"] == word and c.get("grammar") and int(k.split("-")[0]) == at:
                    c["grammar"]["summary"] = c["meaning"] = meaning
                    hit += 1
            for p in d["phrases"].values():
                for r in p["rows"]:
                    if r["text"] == word and r.get("grammar") and r["start"] == at:
                        r["grammar"] = r["gloss"] = meaning
            if not hit:
                sys.exit(f"no grammar card for {key} in {d['sentence']}")
        # Curly quotes in the notes, as the site sets them.
        for senses in d["words"].values():
            for sn in senses:
                if sn.get("note"):
                    sn["note"]["text"] = re.sub(r'"([^"]*)"', "\u201c\\1\u201d", sn["note"]["text"])
    got = {d["sentence"]: d for d in new}
    out = {s: got.get(s) or keep[s] for s in NEW}
    path = os.path.join(outdir, "desk-data.js")
    with open(path, "w", encoding="utf-8") as f:
        f.write("// Made by scripts/desk-data.py from the app's own lookups. Don't edit by hand.\n")
        f.write("window.LONGYAN_DESK = " + json.dumps(out, ensure_ascii=False, separators=(",", ":")) + ";\n")
    print("wrote", path + ":", len(out), "sentences,", os.path.getsize(path) // 1024, "KB")
    write_open(out, outdir)


if __name__ == "__main__":
    main()
