#!/bin/bash
# Usage: bash plan/poc-transcription/make-nlm-apply.sh "<MoM.md>"...  → needs <stem>.nlm-answers.txt; rewrites the MoM in place (original copied to the PoC work folder) and writes <stem>.nlm-open.txt
set -u
B="$HOME/Documents/MeetingTranscriber PoC/notes/before-nlm"
mkdir -p "$B"
for mom in "$@"; do
  stem="${mom%.md}"
  ans="$stem.nlm-answers.txt"
  [ -s "$ans" ] || { echo "skip (no answers): $(basename "$mom")"; continue; }
  [ -e "$B/$(basename "$mom")" ] && { echo "skip (already applied): $(basename "$mom")"; continue; }
  tmp=$(mktemp); raw=$(mktemp)
  {
    cat <<EOF
You correct a Thai meeting summary (MoM) using answers from NotebookLM, which listened to the meeting audio. Today is $(date +%F).
Rules:
- Apply an answer only where NotebookLM quotes a heard sentence and states a value. Change only the words that answer is about; keep every other line exactly as it is.
- An item the MoM marked unsure ("(?)", "(ฟังไม่ชัด)", "ไม่ชัด") and NotebookLM settled: write the heard value and drop the mark. Update the MoM's correction/glossary lines the same way.
- NotebookLM says "ไม่มีในเสียง" about a value the MoM states WITHOUT an unsure mark: do not delete it; keep it and add " (NotebookLM ไม่ได้ยิน — รอเจ้าของ)", and list it as open.
- NotebookLM says "ไม่มีในเสียง" about something the MoM had marked unsure: remove that unsure claim.
- NotebookLM's own answer is unsure (gives two options, says "หรือ", writes a common word where a person's name is expected, or contradicts itself): keep the MoM's text with its mark and list it as open.
- Every change to a person's name or nickname is also an open item ("ชื่อ: <before> → <after> — เจ้าของตรวจการสะกด"): the owner checks names, NotebookLM checks what was said.
- Never add facts that answer no question. Speaker labels: you may add a name NotebookLM gives for a speaker label.
- Directly under the first heading line, insert one line: "> แก้ $(date +%F) ตามคำตอบ NotebookLM — เหลือให้เจ้าของตรวจ: <short list, or ไม่มี>" followed by one blank line.
Output exactly three parts, nothing else:
=====MOM=====
<the full corrected MoM>
=====CHANGES=====
<one line per change: question number, before → after>
=====OPEN=====
<one line per open item in Thai: question number, what is unsure, what the owner should check; or ไม่มี>

MoM:
EOF
    cat "$mom"
    printf '\n\nOwner-confirmed spellings and team terms (these override NotebookLM; a NotebookLM spelling that contradicts them is not applied and not listed as open):\n'
    sed -n '/^## Team terms/,/^Do NOT include/p' "$HOME/Library/Application Support/Team Recorder/mom-template.md" | grep -v '^Do NOT include'
    printf '\n\nNotebookLM answers:\n'
    cat "$stem".nlm-answers*.txt
  } > "$tmp"
  env -i HOME="$HOME" USER="$USER" PATH="/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin" CLAUDE_CODE_SAFE_MODE=1 claude -p - --model sonnet --tools "" --strict-mcp-config < "$tmp" > "$raw"
  rc=$?
  rm -f "$tmp"
  python3 - "$raw" "$mom" "$stem" "$B" "$rc" <<'PY'
import sys, shutil, os, re
raw, mom, stem, B, rc = sys.argv[1:]
t = open(raw).read()
ok = rc == "0" and all(m in t for m in ("=====MOM=====", "=====CHANGES=====", "=====OPEN====="))
if ok:
    new = t.split("=====MOM=====", 1)[1].split("=====CHANGES=====", 1)[0].strip() + "\n"
    old = open(mom).read()
    ok = new.startswith(old.splitlines()[0]) and len(new) > 0.7 * len(old)
    ok = ok and not re.search(r"REMOVED|^#+ *Q-|=====", new, re.M)
if not ok:
    print("FAIL:", os.path.basename(mom), "(MoM left unchanged)"); sys.exit(0)
changes = t.split("=====CHANGES=====", 1)[1].split("=====OPEN=====", 1)[0].strip()
opn = t.split("=====OPEN=====", 1)[1].strip()
shutil.copy2(mom, os.path.join(B, os.path.basename(mom)))
open(mom, "w").write(new)
open(stem + ".nlm-open.txt", "w").write("เปลี่ยน:\n" + changes + "\n\nเหลือให้เจ้าของตรวจ:\n" + opn + "\n")
print("ok:", os.path.basename(mom), "| changes", len([l for l in changes.splitlines() if l.strip()]), "| open", 0 if opn.strip() == "ไม่มี" else len([l for l in opn.splitlines() if l.strip()]))
PY
  rm -f "$raw"
done
