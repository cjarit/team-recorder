import argparse
import csv
import os
import re
import sys
import tempfile
import unicodedata

ZW = re.compile(r"[​‌‍﻿]")
LATIN = re.compile(r"[A-Za-z]")
LINE_LABEL = re.compile(r"^\[[\d:]+\]\s*(?:[A-Z]_)?S\d+:", re.M)


def norm(s):
    return ZW.sub("", unicodedata.normalize("NFC", s)).lower()


def read_tsv(path):
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def split_forms(cell):
    return [x.strip().rstrip("*").strip() for x in (cell or "").split("|") if x.strip()]


def table_index(rows):
    idx = {}
    for r in rows:
        forms = [r["canonical"]] + split_forms(r.get("accepted"))
        idx[norm(r["canonical"])] = {"forms": forms, "wrong": split_forms(r.get("wrong_seen"))}
    return idx


def latin_pattern(form):
    words = [re.escape(w) for w in norm(form).split()]
    return re.compile(r"(?<![a-z0-9])" + r"\s*".join(words) + r"(?![a-z0-9])")


class Text:
    def __init__(self, raw):
        self.spaced = norm(LINE_LABEL.sub("", raw))
        self.compact = re.sub(r"\s+", "", self.spaced)

    def has(self, form):
        if not form:
            return False
        if LATIN.search(form):
            return bool(latin_pattern(form).search(self.spaced))
        return re.sub(r"\s+", "", norm(form)) in self.compact


def score(transcript, key_rows, terms, people):
    text = Text(transcript)
    out = {"term": [], "person": []}
    for row in key_rows:
        typ = row["type"]
        if typ not in out:
            continue
        table = terms if typ == "term" else people
        entry = table.get(norm(row["item"]), {"forms": [row["item"]], "wrong": []})
        forms = list(dict.fromkeys([row["item"]] + entry["forms"]))
        hit = next((f for f in forms if text.has(f)), None)
        wrong = [w for w in entry["wrong"] if text.has(w)]
        status = "found" if hit else ("wrong_form" if wrong else "missing")
        out[typ].append((row["item"], status, hit or ";".join(wrong)))
    known = set()
    for table in (terms, people):
        for e in table.values():
            for f in e["forms"] + e["wrong"]:
                known.update(norm(f).split())
    for row in key_rows:
        known.update(norm(row["item"]).split())
    unknown = {}
    for tok in re.findall(r"[a-z][a-z0-9'\-]{1,}", text.spaced):
        if tok not in known:
            unknown[tok] = unknown.get(tok, 0) + 1
    return out, unknown


def people_sweep(transcript, people):
    text = Text(transcript)
    found, wrong = [], []
    for e in people.values():
        hit = next((f for f in e["forms"] if text.has(f)), None)
        if hit:
            found.append(e["forms"][0])
        wrong += [(e["forms"][0], w) for w in e["wrong"] if text.has(w)]
    return found, wrong


def report(out, unknown, show_people):
    for typ, label in (("term", "Terms"), ("person", "People")):
        rows = out[typ]
        found = sum(1 for _, s, _ in rows if s == "found")
        print(f"{label}: {found}/{len(rows)} found")
        for item, status, detail in rows:
            if status == "found":
                continue
            shown = item if (typ == "term" or show_people) else "(name hidden)"
            print(f"  {status:10} {shown}" + (f"  [{detail}]" if detail and (typ == "term" or show_people) else ""))
    top = sorted(unknown.items(), key=lambda kv: -kv[1])[:40]
    print(f"Unknown Latin tokens: {len(unknown)} distinct; top: " + ", ".join(f"{k}×{v}" for k, v in top))


def self_test():
    d = tempfile.mkdtemp()
    def w(name, text):
        p = os.path.join(d, name)
        open(p, "w", encoding="utf-8").write(text)
        return p
    terms = table_index(read_tsv(w("t.tsv", "canonical\taccepted\twrong_seen\tsources\tcount\n"
                                       "Gold Wallet\tโกลด์วอลเล็ต\tโกลวอเลท\t\t1\n"
                                       "Dev\t\t\t\t1\n"
                                       "Coach Mark\tโค้ชมาร์ค*\t\t\t1\n")))
    people = table_index(read_tsv(w("p.tsv", "canonical\taccepted\twrong_seen\tsources\tnote\tconfirmed\n"
                                        "โบ๊ท\tP'Boat\tโบ๊ต\t\t\t\n")))
    key = read_tsv(w("k.tsv", "item\ttype\tline\tanchor\n"
                              "Gold Wallet\tterm\t1\tx\nDev\tterm\t1\tx\nCoach Mark\tterm\t1\tx\nโบ๊ท\tperson\t1\tx\n"))
    base = "วันนี้คุยเรื่อง Gold Wallet กับทีม Dev แล้วพี่โบ๊ทเสนอให้ใส่ Coach Mark"
    def found(t, typ):
        o, _ = score(t, key, terms, people)
        return {i: s for i, s, _ in o[typ]}
    checks = []
    b = found(base, "term")
    checks.append(("baseline finds all 3 terms", all(s == "found" for s in b.values())))
    t1 = found(base.replace("Coach Mark", ""), "term")
    checks.append(("removing one term drops recall by exactly one",
                   sum(s == "found" for s in t1.values()) == 2 and t1["Coach Mark"] == "missing"))
    t2 = found(base.replace("Gold Wallet", "โกลวอเลท"), "term")
    checks.append(("a listed wrong form is reported as wrong_form", t2["Gold Wallet"] == "wrong_form"))
    t3 = found(base.replace("Gold Wallet", "โกลด์ วอลเล็ต"), "term")
    checks.append(("an accepted Thai form (with a space) counts as found", t3["Gold Wallet"] == "found"))
    t4 = found(base.replace("ทีม Dev", "ทีม device"), "term")
    checks.append(("a Latin term inside a longer word does not count", t4["Dev"] == "missing"))
    t4b = found(base.replace("ทีม Dev", "ทีม webdev"), "term")
    checks.append(("a Latin term at the end of a longer word does not count", t4b["Dev"] == "missing"))
    t5 = found(base.replace("Gold Wallet", "goldwallet"), "term")
    checks.append(("glued Latin words still count", t5["Gold Wallet"] == "found"))
    p1 = found(base.replace("พี่โบ๊ท", "พี่โบ๊ต"), "person")
    checks.append(("a misheard name is reported as wrong_form", p1["โบ๊ท"] == "wrong_form"))
    p2 = found(base.replace("พี่โบ๊ท", "P'Boat"), "person")
    checks.append(("an accepted name form counts as found", p2["โบ๊ท"] == "found"))
    sf, sw = people_sweep(base.replace("พี่โบ๊ท", "พี่โบ๊ต"), people)
    checks.append(("people sweep reports a misheard name as wrong, not heard", sf == [] and sw == [("โบ๊ท", "โบ๊ต")]))
    _, u = score("[00:00] S1: " + base + "\n[1:02:03] S12: " + base + "\n[0:05] R_S2: " + base + "\n[0:06] M_S1: " + base, key, terms, people)
    checks.append(("timestamp and speaker labels are not counted as words", not ({"s1", "s12", "r_s2", "m_s1"} & set(u))))
    ok = True
    for name, passed in checks:
        print(("PASS " if passed else "FAIL ") + name)
        ok &= passed
    return ok


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("transcript", nargs="?")
    ap.add_argument("key", nargs="?")
    ap.add_argument("terms", nargs="?")
    ap.add_argument("people", nargs="?")
    ap.add_argument("--show-people", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--all-people", action="store_true")
    a = ap.parse_args()
    if a.self_test:
        sys.exit(0 if self_test() else 1)
    out, unknown = score(open(a.transcript, encoding="utf-8").read(), read_tsv(a.key),
                         table_index(read_tsv(a.terms)), table_index(read_tsv(a.people)))
    report(out, unknown, a.show_people)
    if a.all_people:
        found, wrong = people_sweep(open(a.transcript, encoding="utf-8").read(), table_index(read_tsv(a.people)))
        print(f"People table sweep: {len(found)} names heard, {len(wrong)} wrong forms")
        if a.show_people:
            print("  heard: " + ", ".join(found))
            print("  wrong: " + ", ".join(f"{c}←{w}" for c, w in wrong))


if __name__ == "__main__":
    main()
