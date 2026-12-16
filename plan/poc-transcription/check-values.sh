#!/bin/bash
# Run: bash check-values.sh <mom.md> <transcript.txt> <template.md> <out.md>  -> second Claude call: checks every number, date, time, duration, money and person name in the MoM against the transcript and rewrites unsupported ones; writes <out.md>, <out.md>.values.txt and <out.md>.changes.txt.
mom="$1"; tr="$2"; tpl="$3"; out="$4"
[ -f "$mom" ] && [ -f "$tr" ] && [ -f "$tpl" ] && [ -n "$out" ] || { echo "usage: bash check-values.sh <mom.md> <transcript.txt> <template.md> <out.md>"; exit 2; }
{
cat <<'P'
You check one thing in Thai meeting notes (MoM) written from a speech-recognition transcript: every value. A value is a number, date, month, weekday, time, duration, amount of money, count, version, or a person's name.

For each value in the MoM, find what the transcript says:
- Supported: the transcript has the same value, or a sound-alike whose meaning is certain from the surrounding talk (e.g. "ทุก 3 บิน" while discussing refreshing a price = every 3 seconds; "Jam" next to December = January), or the names list below maps the heard form to that name. Keep it.
- Not supported: the transcript does not have it, the MoM combined or moved it (e.g. a start date reused as another task's deadline), or more than one value is possible. Rewrite it as what the transcript actually has, in quotes, followed by (ฟังไม่ชัด); or, if the transcript has nothing, remove the value and keep the rest of the sentence true.
- Do not change the meeting date, time and title in the heading block; they were given by the system.
- Change nothing else: no rewording, no new content, same structure and order.

Work line by line; do not skip tables, task rows, due dates or the uncertain-words list. Treat a value that is repeated as one check per occurrence.

Output exactly three parts, in this order:
1. Every value occurrence, one per line: MoM line number | value | transcript evidence (timestamp + quote) or "none" | keep / rewrite / remove.
2. A line containing only =====MOM===== and then the full corrected MoM in Markdown.
3. A line containing only =====CHANGES===== and then one line per change: MoM text before → after | transcript evidence. Write "none" if nothing changed.

Names list (team nicknames and their misheard forms):
P
sed -n '/^## People/,/^Do NOT include the full transcript/p' "$tpl" | sed '$d'
printf '\n----- MoM -----\n'; cat "$mom"
printf '\n----- Transcript -----\n'; cat "$tr"
} > "$out.prompt.txt"
env -i HOME="$HOME" USER="$USER" PATH="/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin" CLAUDE_CODE_SAFE_MODE=1 claude -p - --model sonnet --tools "" --strict-mcp-config < "$out.prompt.txt" > "$out.raw" || { echo "check-values: call failed; MoM left unchanged" >&2; cp "$mom" "$out"; exit 1; }
sed -E -i '' 's/^[#* ]*(=====(MOM|CHANGES)=====)[* ]*$/\1/' "$out.raw"
grep -q '^=====MOM=====$' "$out.raw" && grep -q '^=====CHANGES=====$' "$out.raw" || { echo "check-values: markers missing; MoM left unchanged" >&2; cp "$mom" "$out"; exit 1; }
sed '/^=====MOM=====$/,$d' "$out.raw" > "$out.values.txt"; sed -e '1,/^=====MOM=====$/d' -e '/^=====CHANGES=====$/,$d' "$out.raw" > "$out"; sed '1,/^=====CHANGES=====$/d' "$out.raw" > "$out.changes.txt"
[ -s "$out" ] || { cp "$mom" "$out"; echo "check-values: empty MoM; original kept" >&2; exit 1; }
rm -f "$out.raw" "$out.prompt.txt"; echo "$out ($(grep -vc '^none$' "$out.changes.txt") changes)"
