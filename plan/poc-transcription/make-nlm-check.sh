#!/bin/bash
# Usage: bash plan/poc-transcription/make-nlm-check.sh <MoM.md>...  → writes <stem>.nlm-check.txt beside each MoM (skips ones that exist); PART=2 writes <stem>.nlm-check-2.txt with up to 20 further questions not asked in part 1
set -u
for mom in "$@"; do
  stem="${mom%.md}"
  out="$stem.nlm-check.txt"
  extra=""
  if [ "${PART:-1}" = 2 ]; then
    [ -s "$out" ] || { echo "skip (no part 1): $(basename "$mom")"; continue; }
    extra="Part 1 already asked the questions below. Ask only about spots and values NOT covered there, numbered from 1. If nothing is left, output exactly: NONE
Part 1:
$(grep -E '^[0-9]+\.' "$out")"
    out="$stem.nlm-check-2.txt"
    [ -s "$out" ] && { echo "skip (exists): $(basename "$out")"; continue; }
  fi
  [ -s "$out" ] && { echo "skip (exists): $(basename "$out")"; continue; }
  base=$(basename "$stem")
  ymd=${base:0:10}; hm=${base:11:4}; title=${base:16}
  audio="$title - ${hm:0:2}-${hm:2:2}_${ymd:8:2}-${ymd:5:2}-${ymd:0:4}.m4a"
  tmp=$(mktemp)
  {
    cat <<'EOF'
Below is a Thai meeting summary (MoM) written from an automatic transcript. The owner will ask NotebookLM, which has the meeting audio, to check it.
Write numbered questions in Thai, one per line, nothing else (no heading, no intro, no blank lines). At most 20 questions.
Include, in this order:
1. Every spot the MoM marks as unsure: "(?)", "(ฟังไม่ชัด)", "ไม่ชัด", or a "X → Y" correction line. Ask what was really said, quoting what the MoM wrote, e.g. ชื่อที่ได้ยินว่า "น้ำฝ้า" ถูกพูดถึงไหม สะกดว่าอะไร
2. Every number, date, weekday, deadline and task owner in the decisions and the task table, even when not marked unsure, ending with (บันทึกเขียนว่า <value>).
3. Last question, always: ในประชุมนี้มีคนพูดกี่คน (นับจากเสียงที่ต่างกัน ไม่ต้องบอกชื่อ)
Merge questions about the same fact. Ask about what was said; never put the answer you expect in the question except as (บันทึกเขียนว่า ...).

EOF
    printf '%s\n\nMoM:\n' "$extra"
    cat "$mom"
  } > "$tmp"
  q=$(env -i HOME="$HOME" USER="$USER" PATH="/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin" CLAUDE_CODE_SAFE_MODE=1 claude -p - --model sonnet --tools "" --strict-mcp-config < "$tmp")
  rc=$?
  rm -f "$tmp"
  [ $rc -ne 0 ] || [ -z "$q" ] && { echo "FAIL: $(basename "$mom")" >&2; continue; }
  [ "$q" = "NONE" ] && { echo "nothing left: $(basename "$mom")"; continue; }
  {
    printf 'ใน notebook นี้มีไฟล์เสียงประชุม 1 ไฟล์: "%s"\n\n' "$audio"
    cat <<'EOF'
กติกา:
- ตอบจากเสียงที่มีคนพูดในไฟล์เท่านั้น ห้ามใช้สไลด์ แชต หรือความรู้ทั่วไป
- ตอบทุกข้อตามเลขข้อ ห้ามข้าม
- แต่ละข้อตอบ 3 ส่วน: (1) เวลาในไฟล์ นาที:วินาที (2) ประโยคที่ได้ยินคำต่อคำ (3) ค่าที่ได้ยินจริง
- ถ้าไม่มีใครพูด ตอบว่า "ไม่มีในเสียง" ห้ามเดา

EOF
    printf '%s\n' "$q"
  } > "$out"
  echo "ok: $(basename "$out") ($(grep -cE '^[0-9]+\.' "$out") questions)"
done
