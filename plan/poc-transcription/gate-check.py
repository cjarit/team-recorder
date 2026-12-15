#!/usr/bin/env python3
# Usage: python3 plan/poc-transcription/gate-check.py [handoff.json] [notes-dir]   (defaults: the app's queue and ~/Documents/Meeting Notes)
import json, os, re, sys, datetime as dt

home = os.path.expanduser("~")
queue = sys.argv[1] if len(sys.argv) > 1 else f"{home}/Library/Application Support/Team Recorder/handoff.json"
notes = sys.argv[2] if len(sys.argv) > 2 else f"{home}/Documents/Meeting Notes"

def heading(md):
    text = open(md, encoding="utf-8").read(2000)
    t = re.search(r"^#\s*บันทึกการประชุม\s*-\s*(.+?)\s*$", text, re.M)
    d = re.search(r"\*\*วันที่:\*\*\s*(\S+)", text)
    h = re.search(r"\*\*เวลา:\*\*\s*(\S+)", text)
    return (t and t.group(1), d and d.group(1), h and h.group(1))

items = json.load(open(queue))
files = set(os.listdir(notes)) if os.path.isdir(notes) else set()
bad_any = False
for n, it in enumerate(items, 1):
    state = list(it["state"])[0]
    date, hhmm = it["start"].split(" ")
    stem = f"{date} {hhmm.replace(':', '')} {it['title']}"
    md = os.path.join(notes, stem + ".md")
    rows = []
    rows.append(("done", state == "done", state))
    rows.append(("no retries", it["attempts"] == 0 and not it.get("lastError"), f"attempts {it['attempts']}, {it.get('lastError')}"))
    have = {s for s in (".md", ".checks.txt", ".txt") if stem + s in files}
    rows.append(("files", have == {".md", ".checks.txt", ".txt"}, ",".join(sorted(have)) or "none"))
    left = [f for f in files if f.startswith(stem) and f.endswith((".draft.md", ".prompt.txt", ".raw", ".values.txt"))]
    rows.append(("no temp files", not left, f"{len(left)} left"))
    if os.path.exists(md):
        t, d, h = heading(md)
        rows.append(("title/date/time", (t, d, h) == (it["title"], date, hhmm), "match" if (t, d, h) == (it["title"], date, hhmm) else "heading differs"))
        if os.path.exists(it["path"]):
            mins = (os.path.getmtime(md) - os.path.getmtime(it["path"])) / 60
            rows.append(("end -> MoM", True, f"{mins:.0f} min"))
    else:
        rows.append(("title/date/time", False, "no MoM"))
    bad = [r for r in rows if not r[1]]
    bad_any |= bool(bad)
    print(f"G{n} {date} {hhmm} [{'PASS' if not bad else 'FAIL'}]")
    for name, ok, info in rows:
        print(f"  {'ok  ' if ok else 'FAIL'} {name}: {info}")
sys.exit(1 if bad_any else 0)
