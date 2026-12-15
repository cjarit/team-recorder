#!/bin/bash
# Run: bash handoff-poc.sh "<recording> - HH-MM_DD-MM-YYYY.m4a"  -> Phase 1 step 0 by hand: guard, MeetingTranscriber transcript (opens the app if needed), MoM, value check; writes <stem>.txt, <stem>.md and <stem>.checks.txt into ~/Documents/Meeting Notes/. Template: $MOM_TEMPLATE (default App Support/Team Recorder/mom-template.md, kept outside the repo).
here="$(cd "$(dirname "$0")" && pwd)"
rec="$1"; out_dir="${MOM_DIR:-$HOME/Documents/Meeting Notes}"; tpl="${MOM_TEMPLATE:-$HOME/Library/Application Support/Team Recorder/mom-template.md}"
base="$(basename "$rec" .m4a)"
[[ "$base" =~ ^(.*)\ -\ ([0-9]{2})-([0-9]{2})_([0-9]{2})-([0-9]{2})-([0-9]{4})$ ]] || { echo "name is not '<title> - HH-MM_DD-MM-YYYY.m4a': $base"; exit 2; }
title="${BASH_REMATCH[1]}"; hhmm="${BASH_REMATCH[2]}${BASH_REMATCH[3]}"; start="${BASH_REMATCH[6]}-${BASH_REMATCH[5]}-${BASH_REMATCH[4]} ${BASH_REMATCH[2]}:${BASH_REMATCH[3]}"
[ -f "$rec" ] && [ -f "$tpl" ] || { echo "missing recording or template"; exit 2; }
api=http://127.0.0.1:9876; tok="$HOME/Library/Application Support/MeetingTranscriber/.rpc-token"
up() { [ "$(curl -s -o /dev/null --max-time 3 -w '%{http_code}' -H "Authorization: Bearer $(cat "$tok" 2>/dev/null)" $api/v1/watch)" = 200 ]; }
if ! up; then bash "$here/mt-guard.sh" open -a /Applications/MeetingTranscriber.app || exit 1; for i in $(seq 1 30); do up && break; sleep 2; done; up || { echo "MeetingTranscriber API not reachable"; exit 1; }; fi
r=$(bash "$here/mt-guard.sh" curl -s -X POST $api/v1/transcribe -H "Authorization: Bearer $(cat "$tok")" -H "Content-Type: application/json" -d "$(python3 -c 'import json,sys;print(json.dumps({"path":sys.argv[1],"maxWaitSeconds":0}))' "$rec")") || exit 1
job=$(echo "$r" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("jobID",""))'); [ -n "$job" ] || { echo "submit failed: $r"; exit 1; }
echo "job $job submitted $(date +%T)"
while :; do s=$(curl -s -H "Authorization: Bearer $(cat "$tok")" $api/v1/jobs/$job); st=$(echo "$s" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("state",""))' 2>/dev/null); [ "$st" = done ] && break; [ "$st" = error ] && { echo "job error: $s"; exit 1; }; sleep 30; done
trp=$(echo "$s" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("transcriptPath",""))'); echo "transcript done $(date +%T)"
mkdir -p "$out_dir"; stem="${start%% *} $hhmm $title"
cp "$trp" "$out_dir/$stem.txt" && bash "$here/make-mom.sh" "$out_dir/$stem.txt" "$title" "$start" "$tpl" "$out_dir/$stem.draft.md" >/dev/null || exit 1
bash "$here/check-values.sh" "$out_dir/$stem.draft.md" "$out_dir/$stem.txt" "$tpl" "$out_dir/$stem.md" || echo "value check failed: the unchecked draft was copied as the MoM" >&2
mv -f "$out_dir/$stem.md.changes.txt" "$out_dir/$stem.checks.txt" 2>/dev/null; rm -f "$out_dir/$stem.draft.md" "$out_dir/$stem.md.values.txt"
echo "MoM done $(date +%T)"
