#!/bin/bash
# Usage: bash plan/poc-transcription/handoff-builtin-test.sh [path/to/TeamRecorderBar.app]   (~16 min; needs `make menu-bar` first; not while recording)
#        bash plan/poc-transcription/handoff-builtin-test.sh --check <handoff.json> <notes-dir> <hook.log> <transcriber.log>
#        bash plan/poc-transcription/handoff-builtin-test.sh --merge <backup.json|-> <result.json> <test-dir> <out.json>
# Queue regression test for the built-in engine: a stub transcriber and a stub after-transcript command stand in for the real ones.
# Saves and restores the app's own settings; restores the installed app at the end. Refuses to start while the real queue has work;
# a real recording that finishes during the test is carried back into the real queue as pending.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
AS="$HOME/Library/Application Support/Team Recorder"
DOM=com.team-recorder.menu-bar
KEYS="makeMeetingNotes transcriptionEngine transcriberBinary afterTranscriptCommand handoffNotesDir"
TRICKY='Ok $(touch PWNED) "q" Test'

check() {
python3 - "$1" "$2" "$3" "$TRICKY" "$4" <<'PY'
import json, os, sys
q = {i["title"]: i for i in json.load(open(sys.argv[1]))}
notes, hooklog, tricky = sys.argv[2], sys.argv[3], sys.argv[4]
st = lambda t: list(q[t]["state"])[0] if t in q else "absent"
err = lambda t: (q.get(t) or {}).get("lastError") or ""
files = os.listdir(notes) if os.path.isdir(notes) else []
hook = open(hooklog).read() if os.path.exists(hooklog) else ""
tlog = open(sys.argv[5]).read() if os.path.exists(sys.argv[5]) else ""
rows = [
 ("Ok item: done, transcript written", st(tricky) == "done" and f"2026-12-15 1000 {tricky}.txt" in files),
 ("Ok item: command got transcript, title, start, audio as 4 separate arguments", f"ARGS=4|TITLE={tricky}|START=2026-12-15 10:00|" in hook),
 ("Ok item: title not interpreted by a shell", "PWNED" not in files and not os.path.exists(os.path.join(os.path.dirname(notes), "PWNED"))),
 ("Fail Test: failed after 3 attempts", st("Fail Test") == "failed" and q["Fail Test"]["attempts"] == 3),
 ("Fail Test: error names the transcriber exit and its last stderr line", "transcriber exit 4" in err("Fail Test") and "planted failure" in err("Fail Test")),
 ("Fail Test: no transcript and no command run", "2026-12-15 0930 Fail Test.txt" not in files and "TITLE=Fail Test|" not in hook),
 ("Hook Fail: transcript kept, failed after 3 script attempts", st("Hook Fail") == "failed" and q["Hook Fail"]["attempts"] == 3 and "2026-12-15 1030 Hook Fail.txt" in files),
 ("Hook Fail: error names the script exit and its last stderr line", "command exit 7" in err("Hook Fail") and "planted script reason" in err("Hook Fail")),
 ("Hook Fail: script rerun 3 times, recording transcribed once", hook.count("TITLE=Hook Fail|") == 3 and tlog.count("Hook Fail") == 1),
 ("Tracks Test: two-track path from meta passed as --tracks", "TRACKS=" in open(os.path.join(notes, "2026-12-15 1100 Tracks Test.txt")).read() if "2026-12-15 1100 Tracks Test.txt" in files else False),
 ("Quiet Test: dropped (low speech)", st("Quiet Test") == "absent"),
]
bad = 0
for name, ok in rows:
    print(("PASS " if ok else "FAIL ") + name); bad += not ok
sys.exit(1 if bad else 0)
PY
}

merge() {
python3 - "$1" "$2" "$3" "$4" <<'PY'
import json, os, sys
bak, res, T, out = sys.argv[1:]
load = lambda f: json.load(open(f)) if os.path.exists(f) else []
keep = load(bak)
have = {i["path"] for i in keep}
for i in load(res):
    if i["path"].startswith(T + "/") or i["path"] in have: continue
    if "waitingMixdown" not in i["state"]: i.update(state={"pending": {}})
    i.update(attempts=0); i.pop("lastError", None); i.pop("afterScript", None)
    keep.append(i); print("carried over a real recording: " + i["start"])
if keep: json.dump(keep, open(out, "w"), indent=1)
PY
}
busy() { python3 -c "import json,sys;sys.exit(0 if any(list(i['state'])[0] not in('done','failed') for i in json.load(open(sys.argv[1]))) else 1)" "$AS/handoff.json" 2>/dev/null; }

[ "${1:-}" = "--check" ] && { check "$2" "$3" "$4" "$5"; exit $?; }
[ "${1:-}" = "--merge" ] && { merge "$2" "$3" "$4" "$5"; exit $?; }

app="${1:-$here/../../menu-bar/.build/TeamRecorderBar.app}"
[ -d "$app" ] || { echo "no app at $app (run: make menu-bar)"; exit 1; }
recording() { python3 -c "import json,sys;sys.exit(json.load(open(sys.argv[1])).get('state')!='recording')" "$AS/status.json" 2>/dev/null; }
recording && { echo "Team Recorder is recording; run this later"; exit 1; }
busy && { echo "the real queue still has work; run this later"; exit 1; }
[ -d "$AS/whisper/models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3-v20240930" ] || { echo "model folder missing in $AS/whisper"; exit 1; }

T="$(mktemp -d "${TMPDIR:-/tmp}/handoff-builtin.XXXXXX")"; mkdir -p "$T/rec/Tracks" "$T/notes"
[ -f "$AS/handoff.json" ] && cp "$AS/handoff.json" "$T/handoff.json.bak"
for k in $KEYS; do defaults read $DOM $k > "$T/default.$k" 2>/dev/null || rm -f "$T/default.$k"; done

cat > "$T/stub-transcriber.sh" <<'ST'
#!/bin/bash
audio="$1"; shift; out=""; tracks=""
while [ $# -gt 0 ]; do case "$1" in --out) out="$2"; shift;; --tracks) tracks="$2"; shift;; esac; shift; done
echo "$audio" >> "$(dirname "$0")/transcriber.log"
case "$audio" in *"Fail Test"*) echo "ERROR: planted failure" >&2; exit 4;; esac
echo "[00:05] ฉัน: ทดสอบคิว" > "$out"
[ -n "$tracks" ] && echo "[00:09] Speaker 1: TRACKS=$tracks" >> "$out"
exit 0
ST
cat > "$T/stub-hook.sh" <<ST
#!/bin/bash
echo "ARGS=\$#|TITLE=\$2|START=\$3|AUDIO=\$4" >> "$T/hook.log"
case "\$2" in "Hook Fail") echo "planted script reason" >&2; exit 7;; esac
ST
chmod +x "$T/stub-transcriber.sh" "$T/stub-hook.sh"

restore() {
  while recording; do echo "recording in progress; restore waits"; sleep 30; done
  osascript -e 'quit app "TeamRecorderBar"' >/dev/null 2>&1; sleep 4
  cp "$AS/handoff.json" "$T/handoff.json.result" 2>/dev/null
  rm -f "$AS/handoff.json"; merge "$T/handoff.json.bak" "$T/handoff.json.result" "$T" "$AS/handoff.json"
  for k in $KEYS; do
    defaults delete $DOM $k 2>/dev/null
    if [ -f "$T/default.$k" ]; then v="$(cat "$T/default.$k")"; case "$k" in makeMeetingNotes) defaults write $DOM $k -bool "$([ "$v" = 1 ] && echo true || echo false)";; *) defaults write $DOM $k -string "$v";; esac; fi
  done
  open /Applications/TeamRecorderBar.app
  echo "restored installed app and its settings; test files in $T"
}
trap restore EXIT

for n in "Fail Test - 09-30" "$TRICKY - 10-00" "Hook Fail - 10-30" "Tracks Test - 11-00" "Quiet Test - 11-30"; do : > "$T/rec/$n""_15-12-2026.m4a"; done
: > "$T/rec/Tracks/Tracks Test - 11-00_15-12-2026.m4a"
osascript -e 'quit app "TeamRecorderBar"' >/dev/null 2>&1; sleep 4
recording && { echo "recording started; aborting"; exit 1; }
python3 - "$T" "$AS/handoff.json" "$TRICKY" <<'PY'
import json, sys, datetime as d
T, F, tricky = sys.argv[1:]
t = (d.datetime.now(d.timezone.utc)).strftime("%Y-%m-%dT%H:%M:%SZ")
def mk(title, hhmm, state):
    return {"path": f"{T}/rec/{title} - {hhmm}_15-12-2026.m4a", "title": title, "start": "2026-12-15 " + hhmm.replace("-", ":"),
            "state": {state: {}}, "attempts": 0, "addedAt": t, "updatedAt": t}
json.dump([mk("Fail Test", "09-30", "pending"), mk(tricky, "10-00", "pending"), mk("Hook Fail", "10-30", "pending"),
           mk("Tracks Test", "11-00", "waitingMixdown"), mk("Quiet Test", "11-30", "waitingMixdown")], open(F, "w"), indent=1)
PY
defaults write $DOM makeMeetingNotes -bool true
defaults write $DOM transcriptionEngine -string builtin
defaults write $DOM transcriberBinary -string "$T/stub-transcriber.sh"
defaults write $DOM afterTranscriptCommand -string "$T/stub-hook.sh"
defaults write $DOM handoffNotesDir -string "$T/notes"
open "$app"; sleep 15
python3 - "$T" <<'PY'
import json, sys
T = sys.argv[1]
json.dump({"speechRatio": 0.5, "durationSec": 600, "mixedAt": "stub", "tracks": f"{T}/rec/Tracks/Tracks Test - 11-00_15-12-2026.m4a"}, open(f"{T}/rec/Tracks Test - 11-00_15-12-2026.m4a.meta.json", "w"))
json.dump({"speechRatio": 0.01, "durationSec": 600, "mixedAt": "stub"}, open(f"{T}/rec/Quiet Test - 11-30_15-12-2026.m4a.meta.json", "w"))
PY

last=""
for i in $(seq 1 80); do
  s=$(python3 -c "import json,sys;print(' | '.join(f\"{x['title'][:9]}:{list(x['state'])[0]}:{x['attempts']}\" for x in json.load(open(sys.argv[1]))))" "$AS/handoff.json")
  [ "$s" != "$last" ] && echo "$(date +%T) $s" && last="$s"
  python3 -c "
import json,sys
q=json.load(open(sys.argv[1])); st={x['title']:list(x['state'])[0] for x in q}
sys.exit(0 if st.get('Fail Test')=='failed' and all(v in('done','failed') for v in st.values()) and 'Quiet Test' not in st else 1)" "$AS/handoff.json" && break
  sleep 15
done
check "$AS/handoff.json" "$T/notes" "$T/hook.log" "$T/transcriber.log"; result=$?
exit $result
