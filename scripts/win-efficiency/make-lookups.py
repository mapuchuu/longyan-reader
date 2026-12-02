#!/usr/bin/env python3
"""Writes the benchmark's lookups (scripts/win-efficiency/*.tsv): passage, start, end, in UTF-16
units, as BridgeCheck reads them. The passage is ours (written for this test), long enough that
a word in the middle gets the full 160 characters before and 80 after, as in an article.
Windows gives the core 200 characters each way (SelectionReader.cs, Around), so each lookup
carries the text from 200 before the selection to 200 after it."""
import os

PASSAGE = (
    "小林去年从老家搬到上海，在一家做外贸的小公司上班。刚来的时候他谁也不认识，周末只能一个人在出租屋里看书、做饭。"
    "公司里的同事都很忙，没有人有时间带他熟悉业务，他只好自己一点一点地摸索。有一次经理让他给国外的客户打电话，"
    "他紧张得连话都说不清楚，挂了电话以后才发现把交货的日期说错了。经理没有批评他，只是让他把这件事的经过写下来，"
    "第二天开会的时候讲给大家听。从那以后，他每天下班都留在办公室练习，把常用的句子抄在本子上，一遍一遍地念。"
    "半年过去了，他不但能独立处理订单，还带了两个新来的实习生。朋友问他累不累，他笑着说，累是累，"
    "可是这份工作让他觉得自己还行，日子也有了奔头。今年春节他打算请父母来上海住几天，带他们去外滩走走，尝尝这里的小吃。"
)
# (label, selected text, the text just before it when it isn't the first occurrence)
WORDS = [
    ("word, several senses", "经过", "这件事的"),
    ("word, one sense", "开会", ""),
    ("character, many senses", "讲", ""),
    ("word, one sense", "办公室", ""),
    ("word", "句子", ""),
    ("character, same sentence as the last", "念", ""),
    ("character, many senses", "行", "自己还"),
    ("word", "打算", ""),
]
PHRASES = [
    ("part of a sentence", "把常用的句子抄在本子上", ""),
    ("part of a sentence", "留在办公室练习", ""),
    ("whole sentence", "半年过去了，他不但能独立处理订单，还带了两个新来的实习生。", ""),
]
AROUND = 200

def line(text, before):
    at = PASSAGE.index(before + text) + len(before)
    assert PASSAGE.count(before + text) == 1, text
    lo, hi = max(0, at - AROUND), min(len(PASSAGE), at + len(text) + AROUND)
    passage = PASSAGE[lo:hi]
    assert all(ord(c) < 0x10000 for c in passage)   # so characters are UTF-16 units
    return f"{passage}\t{at - lo}\t{at - lo + len(text)}"

def write(name, head, rows):
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), name)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(head)
        for r in rows:
            f.write(r + "\n")

words = [line(t, b) for _, t, b in WORDS]
phrases = [line(t, b) for _, t, b in PHRASES]
# The main set: word cards as in an article, then phrase cards.
write("lookups.tsv", "# Made by make-lookups.py. 8 word cards with full context, then 3 phrase cards.\n", words + phrases)
# Unload and reload: a card, idle past LONGYAN_IDLE_UNLOAD (run.sh sets 15 s), a card again;
# then the working set given back (as under memory pressure) and a card again.
write("reload.tsv", "# Made by make-lookups.py. For run.sh's reload settings.\n",
      [words[0], "@mem loaded", "@wait 25", "@mem after the idle unload", words[1], "@mem reloaded",
       "@trim", "@mem trimmed", words[4], "@mem after a card", phrases[0], "@mem end"])
# The eye (BridgeCheck's @eye, @hover, @click lines), in a fresh process: an eye nobody clicked
# (the model loads for it; no request may be made for it on a PC), the first card after that,
# through the eye; an eye on a phrase nobody clicked; the pointer on an eye without a click
# (the work starts, then stops); a card after that.
write("eye.tsv", "# Made by make-lookups.py. For run.sh's eye set.\n",
      ["@eye 6", words[2], "@click", words[0], "@eye 6", phrases[0], "@hover 6", words[6], "@click", words[7]])
# A second selection while the first card's prompt is being read (@second, @second-eye): each
# second word alone first, for its own time; then 经过's card closed 5 s in and 行 selected; the
# whole sentence's card closed 12 s in (inside its long pick request) and 讲, then 开会 (one
# meaning) selected; an eye on a phrase with the pointer on it (its translation started) gone
# after 5 s and 打算 selected.
write("cancel.tsv", "# Made by make-lookups.py. For run.sh's cancel set.\n",
      [words[6], words[2], words[7],
       "@second 5", words[0], words[6],
       "@second 12", phrases[2], words[2],
       "@second 12", phrases[2], words[1],
       "@second-eye 5", phrases[1], words[7]])
# The trace on (run.sh sets LONGYAN_CHECK_TRACE): an eye nobody clicked, a card through the eye,
# one through the shortcut, a phrase through the eye, and a selection with no Chinese (a hint,
# which also writes the line the last card left waiting). BridgeCheck prints the files' lines.
write("trace.tsv", "# Made by make-lookups.py. For run.sh's trace set.\n",
      ["@eye 2", words[3], "@click", words[0], words[1], "@click", phrases[1], "hello world\t0\t5"])
print(len(PASSAGE), "characters;", len(words), "words,", len(phrases), "phrases")
