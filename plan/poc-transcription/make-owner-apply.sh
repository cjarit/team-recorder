#!/bin/bash
# Usage: bash plan/poc-transcription/make-owner-apply.sh "<MoM.md>"...  → needs <stem>.owner-rulings.txt; rewrites the MoM in place (original copied to the PoC work folder) and prints what changed
set -u
B="$HOME/Documents/MeetingTranscriber PoC/notes/before-owner"
mkdir -p "$B"
for mom in "$@"; do
  stem="${mom%.md}"
  rul="$stem.owner-rulings.txt"
  [ -s "$rul" ] || { echo "skip (no rulings): $(basename "$mom")"; continue; }
  [ -e "$B/$(basename "$mom")" ] && { echo "skip (already applied): $(basename "$mom")"; continue; }
  tmp=$(mktemp); raw=$(mktemp)
  {
    cat <<EOF
You update a Thai meeting summary (MoM) with the meeting owner's rulings. The rulings are final and outrank anything the MoM or earlier notes say. Today is $(date +%F).
Rules:
- Apply every ruling everywhere it applies (summary, topics, decisions, task table, open questions, glossary/correction lines). Change nothing else; keep every other line exactly as it is.
- Where the owner says unsure, keep or put "(?)" on that item.
- Replace the "> แก้ ... เหลือให้เจ้าของตรวจ: ..." line under the heading with: "> แก้ $(date +%F) ตามคำตอบ NotebookLM และเจ้าของ — เหลือ: <items still marked (?) because the owner was unsure, or ไม่มี>". If there is no such line, insert it directly under the first heading, followed by one blank line.
Output exactly two parts, nothing else:
=====MOM=====
<the full updated MoM>
=====CHANGES=====
<one line per change: before → after>

Owner rulings:
EOF
    cat "$rul"
    printf '\n\nMoM:\n'
    cat "$mom"
  } > "$tmp"
  env -i HOME="$HOME" USER="$USER" PATH="/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin" CLAUDE_CODE_SAFE_MODE=1 claude -p - --model sonnet --tools "" --strict-mcp-config < "$tmp" > "$raw"
  rc=$?
  rm -f "$tmp"
  python3 - "$raw" "$mom" "$B" "$rc" <<'PY'
import sys, shutil, os, re
raw, mom, B, rc = sys.argv[1:]
t = open(raw).read()
ok = rc == "0" and "=====MOM=====" in t and "=====CHANGES=====" in t
if ok:
    new = t.split("=====MOM=====", 1)[1].split("=====CHANGES=====", 1)[0].strip() + "\n"
    old = open(mom).read()
    ok = new.startswith(old.splitlines()[0]) and len(new) > 0.7 * len(old)
    ok = ok and not re.search(r"REMOVED|^#+ *Q-|=====", new, re.M)
if not ok:
    print("FAIL:", os.path.basename(mom), "(MoM left unchanged)"); sys.exit(0)
shutil.copy2(mom, os.path.join(B, os.path.basename(mom)))
open(mom, "w").write(new)
print("=== ok:", os.path.basename(mom)); print(t.split("=====CHANGES=====", 1)[1].strip())
PY
  rm -f "$raw"
done
