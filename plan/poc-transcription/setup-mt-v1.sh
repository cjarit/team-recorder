#!/bin/bash
# Run: bash setup-mt-v1.sh  -> sets MeetingTranscriber to the V1 settings (large-v3, Thai, transcript only, local API on, its own meeting watching off), restarts it unless Team Recorder is recording, and reads every value back.

here="$(cd "$(dirname "$0")" && pwd)"
d=app.meetingtranscriber
bash "$here/mt-guard.sh" true || exit 1
osascript -e 'tell application "MeetingTranscriber" to quit' 2>/dev/null || true
for i in $(seq 1 20); do pgrep -x MeetingTranscriber >/dev/null || break; sleep 1; done
defaults write $d transcriptionEngine -string whisperKit
defaults write $d whisperKitModel -string openai_whisper-large-v3-v20240930
defaults write $d whisperKitCustomModelEnabled -bool false
defaults write $d whisperLanguage -string th
defaults write $d protocolProvider -string none
defaults write $d debugRPCEnabled -bool true
defaults write $d autoWatch -bool false
want="transcriptionEngine=whisperKit whisperKitModel=openai_whisper-large-v3-v20240930 whisperKitCustomModelEnabled=0 whisperLanguage=th protocolProvider=none debugRPCEnabled=1 autoWatch=0"
bad=0
for kv in $want; do k=${kv%%=*}; v=${kv#*=}; got=$(defaults read $d $k 2>/dev/null); [ "$got" = "$v" ] && echo "OK   $k=$got" || { echo "FAIL $k=$got (want $v)"; bad=1; }; done
bash "$here/mt-guard.sh" open -a /Applications/MeetingTranscriber.app || exit 1
tok="$HOME/Library/Application Support/MeetingTranscriber/.rpc-token"
for i in $(seq 1 30); do c=$(curl -s -o /dev/null --max-time 3 -w "%{http_code}" -H "Authorization: Bearer $(cat "$tok" 2>/dev/null)" http://127.0.0.1:9876/v1/watch); [ "$c" = 200 ] && break; sleep 2; done
w=$(curl -s -H "Authorization: Bearer $(cat "$tok")" http://127.0.0.1:9876/v1/watch)
echo "$w" | grep -q '"watching":false' && echo "OK   API up, watching off" || { echo "FAIL API/watch: $w"; bad=1; }
exit $bad
