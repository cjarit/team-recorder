#!/bin/bash
# Usage: bash plan/poc-transcription/handoff-stub-test.sh [path/to/TeamRecorderBar.app]   (~12 min; needs `make menu-bar` first)
#        bash plan/poc-transcription/handoff-stub-test.sh --check <handoff.json> <notes-dir>
set -u
here="$(cd "$(dirname "$0")" && pwd)"
AS="$HOME/Library/Application Support/Team Recorder"
DOM=com.team-recorder.menu-bar
PORT=9877

check() {
python3 - "$1" "$2" <<'PY'
import json, os, sys
q = {i["title"]: i for i in json.load(open(sys.argv[1]))}
notes = sys.argv[2]
st = lambda t: list(q[t]["state"])[0] if t in q else "absent"
files = os.listdir(notes) if os.path.isdir(notes) else []
rows = [
 ("Fail Test: failed after 3 attempts", st("Fail Test") == "failed" and q["Fail Test"]["attempts"] == 3),
 ("Old Test: timeout path reached done", st("Old Test") == "done"),
 ("Old Test: .md and .checks.txt written", {"2026-12-15 1000 Old Test.md", "2026-12-15 1000 Old Test.checks.txt"} <= set(files)),
 ("no draft/prompt/raw files left", not [f for f in files if f.endswith((".draft.md", ".prompt.txt", ".raw", ".values.txt"))]),
 ("Meta Test: left waitingMixdown after meta", st("Meta Test") not in ("waitingMixdown", "absent")),
 ("Quiet Test: dropped (low speech)", st("Quiet Test") == "absent"),
]
bad = 0
for name, ok in rows:
    print(("PASS " if ok else "FAIL ") + name); bad += not ok
sys.exit(1 if bad else 0)
PY
}

[ "${1:-}" = "--check" ] && { check "$2" "$3"; exit $?; }

app="${1:-$here/../../menu-bar/.build/TeamRecorderBar.app}"
[ -d "$app" ] || { echo "no app at $app (run: make menu-bar)"; exit 1; }
recording() { python3 -c "import json,sys;sys.exit(json.load(open(sys.argv[1])).get('state')!='recording')" "$AS/status.json" 2>/dev/null; }
recording && { echo "Team Recorder is recording; run this later"; exit 1; }

T="$(mktemp -d "${TMPDIR:-/tmp}/handoff-stub.XXXXXX")"; mkdir -p "$T/rec" "$T/notes"
[ -f "$AS/handoff.json" ] && cp "$AS/handoff.json" "$T/handoff.json.bak"
for k in makeMeetingNotes handoffAPIBase handoffNotesDir; do defaults read $DOM $k >/dev/null 2>&1 && { echo "$DOM $k is set; unset it first"; exit 1; }; done

cat > "$T/transcript.txt" <<'TX'
[00:00:05] S1: เริ่มประชุมทดสอบคิวครับ วันนี้คุยเรื่องหน้าจอทดสอบ
[00:00:20] S2: ทีม dev จะเริ่มงานวันที่ 18 มกราคม และส่ง design ภายในวันที่ 10
[00:00:40] S1: โอเค งั้นสรุปว่าทำ 2 หน้าก่อน แล้วค่อยดูเรื่อง notification
TX
cat > "$T/stub.py" <<'PY'
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
T, log = sys.argv[1], open(sys.argv[2], "a", buffering=1)
class H(BaseHTTPRequestHandler):
    def send(self, code, obj):
        b = json.dumps(obj).encode(); self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        log.write(f"GET {self.path}\n")
        if self.path == "/v1/watch": return self.send(200, {"watching": False})
        if self.path.startswith("/v1/jobs/ok1"): return self.send(200, {"jobID": "ok1", "state": "done", "transcriptPath": T})
        self.send(404, {})
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        log.write(f"POST {self.path} {body.get('path', '')}\n")
        if "Fail Test" in body.get("path", ""): return self.send(500, {"error": "planted"})
        self.send(200, {"jobID": "ok1", "state": "waiting"})
    def log_message(self, *a): pass
HTTPServer(("127.0.0.1", int(sys.argv[3])), H).serve_forever()
PY

restore() {
  while recording; do echo "recording in progress; restore waits"; sleep 30; done
  osascript -e 'quit app "TeamRecorderBar"' >/dev/null 2>&1; sleep 4
  cp "$AS/handoff.json" "$T/handoff.json.result" 2>/dev/null
  rm -f "$AS/handoff.json"; [ -f "$T/handoff.json.bak" ] && cp "$T/handoff.json.bak" "$AS/handoff.json"
  for k in makeMeetingNotes handoffAPIBase handoffNotesDir; do defaults delete $DOM $k 2>/dev/null; done
  [ -n "${stub:-}" ] && kill "$stub" 2>/dev/null
  open /Applications/TeamRecorderBar.app
  echo "restored installed app; test files in $T"
}
trap restore EXIT

python3 "$T/stub.py" "$T/transcript.txt" "$T/stub.log" $PORT & stub=$!
sleep 1; curl -s -o /dev/null http://127.0.0.1:$PORT/v1/watch || { echo "stub did not start"; exit 1; }

for n in "Fail Test - 09-30" "Old Test - 10-00" "Meta Test - 10-30" "Quiet Test - 11-00"; do : > "$T/rec/$n""_15-12-2026.m4a"; done
osascript -e 'quit app "TeamRecorderBar"' >/dev/null 2>&1; sleep 4
recording && { echo "recording started; aborting"; exit 1; }
python3 - "$T" "$AS/handoff.json" <<'PY'
import json, sys, datetime as d
T, F = sys.argv[1:]
now = d.datetime.now(d.timezone.utc)
iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ")
def mk(title, hhmm, state, age_min):
    t = iso(now - d.timedelta(minutes=age_min))
    return {"path": f"{T}/rec/{title} - {hhmm}_15-12-2026.m4a", "title": title, "start": "2026-12-15 " + hhmm.replace("-", ":"),
            "state": {state: {}}, "attempts": 0, "addedAt": t, "updatedAt": t}
json.dump([mk("Fail Test", "09-30", "pending", 0), mk("Old Test", "10-00", "waitingMixdown", 31),
           mk("Meta Test", "10-30", "waitingMixdown", 0), mk("Quiet Test", "11-00", "waitingMixdown", 0)], open(F, "w"), indent=1)
PY
defaults write $DOM makeMeetingNotes -bool true
defaults write $DOM handoffAPIBase "http://127.0.0.1:$PORT"
defaults write $DOM handoffNotesDir "$T/notes"
open "$app"; sleep 15
echo '{"speechRatio":0.5,"durationSec":600,"mixedAt":"stub"}' > "$T/rec/Meta Test - 10-30_15-12-2026.m4a.meta.json"
echo '{"speechRatio":0.01,"durationSec":600,"mixedAt":"stub"}' > "$T/rec/Quiet Test - 11-00_15-12-2026.m4a.meta.json"

last=""
for i in $(seq 1 100); do
  s=$(python3 -c "import json,sys;print(' | '.join(f\"{x['title']}:{list(x['state'])[0]}:{x['attempts']}\" for x in json.load(open(sys.argv[1]))))" "$AS/handoff.json")
  [ "$s" != "$last" ] && echo "$(date +%T) $s" && last="$s"
  case "$s" in *"Fail Test:failed"*) case "$s" in *"Old Test:done"*) case "$s" in *"Meta Test:waitingMixdown"*) ;; *) break;; esac;; esac;; esac
  sleep 15
done
check "$AS/handoff.json" "$T/notes"; result=$?
exit $result
