#!/bin/bash
# After-transcript command for Team Recorder (Settings → Transcription → "After a transcript is saved, run").
# Team Recorder calls: notes-hook.sh <transcript.txt> "<title>" "<YYYY-MM-DD HH:MM>" <audio>
# Writes <stem>.md and <stem>.checks.txt beside the transcript (make-mom.sh, then check-values.sh).
# Template: $MOM_TEMPLATE or ~/Library/Application Support/Team Recorder/mom-template.md
set -u
txt="$1"; title="$2"; start="$3"
here="$(cd "$(dirname "$0")" && pwd)"
tpl="${MOM_TEMPLATE:-$HOME/Library/Application Support/Team Recorder/mom-template.md}"
[ -f "$txt" ] && [ -f "$tpl" ] || { echo "notes-hook: transcript or template missing" >&2; exit 2; }
stem="${txt%.txt}"; draft="$stem.draft.md"; md="$stem.md"
bash "$here/make-mom.sh" "$txt" "$title" "$start" "$tpl" "$draft" || exit 3
bash "$here/check-values.sh" "$draft" "$txt" "$tpl" "$md"; check=$?
[ -s "$md" ] || mv "$draft" "$md"
[ -f "$md.changes.txt" ] && mv -f "$md.changes.txt" "$stem.checks.txt"
rm -f "$draft" "$md.values.txt"
note="Meeting notes saved"; [ $check -eq 0 ] || note="Meeting notes saved — values not checked"
osascript -e 'on run argv' -e 'display notification (item 2 of argv) with title "Team Recorder" subtitle (item 1 of argv)' -e 'end run' "$title" "$note" >/dev/null 2>&1
exit 0
