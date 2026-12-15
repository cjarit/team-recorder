#!/bin/bash
# Run: bash run-notes.sh <template.md> <transcript.txt> <out.md>  -> one notes-only call, built the way MeetingTranscriber 0.9.0 builds it (template, diarization note, transcript; claude -p, sonnet, no tools)
set -e
tpl="$1"; tr="$2"; out="$3"
[ -f "$tpl" ] && [ -f "$tr" ] && [ -n "$out" ] || { echo "usage: bash run-notes.sh <template.md> <transcript.txt> <out.md>"; exit 1; }
{
  sed -e 's/{MEETING_DATE}/Unknown/g' -e 's/{MEETING_TIME}/Unknown/g' -e 's/{LANGUAGE}/Thai/g' "$tpl"
  printf '\nNote: The transcript contains speaker labels in brackets. Possible label formats:\n- [SPEAKER_00], [SPEAKER_01] — auto-detected speakers (use Speaker 1, Speaker 2)\n- [Me], [Roman] etc. — the local microphone user\n- [Remote] — remote participant(s) without diarization\n- [Name] — a recognized or named speaker\nUse these labels to identify participants. In the Participants section, list them by name where possible. In the Topics Discussed section, attribute key statements to speakers.'
  cat "$tr"
} > "$out.prompt.txt"
CLAUDE_CODE_SAFE_MODE=1 claude -p - --model sonnet --tools "" --strict-mcp-config < "$out.prompt.txt" > "$out"
echo "$out: $(wc -c < "$out") bytes"
