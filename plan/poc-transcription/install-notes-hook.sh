#!/bin/bash
# Run: bash plan/poc-transcription/install-notes-hook.sh  -> copies the notes hook and its three scripts to
# ~/Library/Application Support/Team Recorder/hooks/ and points Team Recorder's after-transcript command at the copy,
# so notes do not depend on this checkout or its branch. Re-run after changing any of the four scripts.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
dst="$HOME/Library/Application Support/Team Recorder/hooks"
mkdir -p "$dst"
files="notes-hook.sh make-mom.sh check-values.sh claude-call.sh"
for f in $files; do cp "$here/$f" "$dst/"; done
chmod +x "$dst/notes-hook.sh"
defaults write com.team-recorder.menu-bar afterTranscriptCommand -string "$dst/notes-hook.sh"
for f in $files; do cmp -s "$here/$f" "$dst/$f" && echo "OK   $f" || { echo "FAIL $f"; exit 1; }; done
echo "command: $(defaults read com.team-recorder.menu-bar afterTranscriptCommand)"
item="$(sed -n 's/^item="\(.*\)"$/\1/p' "$here/claude-call.sh")"
if security find-generic-password -s "$item" >/dev/null 2>&1; then
  p="$(mktemp)"; echo "say ok" > "$p"
  TR_CLAUDE_NO_FALLBACK=1 bash "$dst/claude-call.sh" "$p" "$p.out" 2>/dev/null && echo "login: long-lived token in Keychain (\"$item\") works" || echo "login: FAIL the token in Keychain (\"$item\") was refused; store it again (notes fall back to the claude login meanwhile)"
  rm -f "$p" "$p.out"
else echo "login: no long-lived token; notes use the claude CLI's own login, which can expire. To set one (once, in Terminal):"
     echo "  1) claude setup-token        -> sign in, select the whole token (it wraps onto a second line) and copy it"
     echo "  2) pbpaste | tr -d '\\n ' | wc -c        -> must print more than 100; if not, copy again"
     echo "  3) security add-generic-password -U -a \"\$USER\" -s \"$item\" -w \"\$(pbpaste | tr -d '\\n ')\""
     echo "  4) bash \"$here/install-notes-hook.sh\"        -> expect: token ... works"
fi
