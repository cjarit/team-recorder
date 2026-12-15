#!/bin/bash
# Run: bash mt-guard.sh <command> [args…]  -> runs the command only while Team Recorder is not recording (use for every MeetingTranscriber launch or job submit). bash mt-guard.sh --self-test checks it.
status="${TEAM_RECORDER_STATUS:-$HOME/Library/Application Support/Team Recorder/status.json}"
recording() { [ -f "$status" ] && grep -q '"state"[[:space:]]*:[[:space:]]*"recording"' "$status"; }
if [ "$1" = "--self-test" ]; then
  d=$(mktemp -d); ok=0
  printf '{\n  "state": "recording"\n}' > "$d/s.json"
  TEAM_RECORDER_STATUS="$d/s.json" bash "$0" touch "$d/ran1" 2>/dev/null; rc=$?
  if [ $rc -ne 0 ] && [ ! -e "$d/ran1" ]; then echo "PASS recording blocks the command"; else echo "FAIL recording blocks the command"; ok=1; fi
  printf '{"state":"recording"}' > "$d/s.json"
  TEAM_RECORDER_STATUS="$d/s.json" bash "$0" touch "$d/ran2" 2>/dev/null
  if [ ! -e "$d/ran2" ]; then echo "PASS compact JSON is read too"; else echo "FAIL compact JSON is read too"; ok=1; fi
  printf '{\n  "state": "waiting"\n}' > "$d/s.json"
  TEAM_RECORDER_STATUS="$d/s.json" bash "$0" touch "$d/ran3"
  if [ -e "$d/ran3" ]; then echo "PASS waiting lets the command run"; else echo "FAIL waiting lets the command run"; ok=1; fi
  rm -rf "$d"; exit $ok
fi
[ $# -gt 0 ] || { echo "usage: bash mt-guard.sh <command> [args…] | --self-test"; exit 2; }
if recording; then
  echo "mt-guard: Team Recorder is recording — not running: $*" >&2
  exit 1
fi
exec "$@"
