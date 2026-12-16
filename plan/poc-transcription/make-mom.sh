#!/bin/bash
# Run: bash make-mom.sh <transcript.txt> "<meeting title>" "<YYYY-MM-DD HH:MM>" <template.md> <out.md>  -> one MoM from a transcript, as run-notes.sh but with the real meeting date, time and title (Sonnet, no tools, safe mode).
tr="$1"; title="$2"; start="$3"; tpl="$4"; out="$5"
[ -f "$tr" ] && [ -n "$title" ] && [ -f "$tpl" ] && [ -n "$out" ] && [[ "$start" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}$ ]] || { echo "usage: bash make-mom.sh <transcript.txt> \"<title>\" \"<YYYY-MM-DD HH:MM>\" <template.md> <out.md>"; exit 2; }
date="${start% *}"; time="${start#* }"
{
  printf 'Meeting metadata:\nDate: %s\nTime: %s\nTitle: %s\nThe date, time and title above are authoritative. Use the title in the heading. Interpret relative time expressions\nin the transcript relative to this meeting date. Do not rely on the model'"'"'s\nassumed current date.\n\n' "$date" "$time" "$title"
  sed -e "s/{MEETING_DATE}/$date/g" -e "s/{MEETING_TIME}/$time/g" -e 's/{LANGUAGE}/Thai/g' "$tpl"
  printf '\nNote: The transcript contains speaker labels in brackets. Possible label formats:\n- [SPEAKER_00], [SPEAKER_01] — auto-detected speakers (use Speaker 1, Speaker 2)\n- [Me], [Roman] etc. — the local microphone user\n- ฉัน: — the person who recorded the meeting, heard on their own microphone (the notes are written for this person)\n- Speaker 1:, Speaker 2: — other participants, separated by voice (a guess: one person can get two labels)\n- [Remote] — remote participant(s) without diarization\n- [Name] — a recognized or named speaker\nUse these labels to identify participants. In the Participants section, list them by name where possible. In the Topics Discussed section, attribute key statements to speakers.'
  cat "$tr"
} > "$out.prompt.txt"
env -i HOME="$HOME" USER="$USER" PATH="/usr/bin:/bin:/usr/sbin:/sbin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin" CLAUDE_CODE_SAFE_MODE=1 claude -p - --model sonnet --tools "" --strict-mcp-config < "$out.prompt.txt" > "$out.tmp" && [ -s "$out.tmp" ] && mv "$out.tmp" "$out" && rm -f "$out.prompt.txt" && echo "$out" || { echo "make-mom: notes call failed" >&2; rm -f "$out.tmp"; exit 1; }
