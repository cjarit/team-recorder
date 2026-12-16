#!/bin/bash
# Run: bash plan/poc-transcription/install-notes-hook.sh  -> copies the notes hook and its two scripts to
# ~/Library/Application Support/Team Recorder/hooks/ and points Team Recorder's after-transcript command at the copy,
# so notes do not depend on this checkout or its branch. Re-run after changing any of the three scripts.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
dst="$HOME/Library/Application Support/Team Recorder/hooks"
mkdir -p "$dst"
cp "$here/notes-hook.sh" "$here/make-mom.sh" "$here/check-values.sh" "$dst/"
chmod +x "$dst/notes-hook.sh"
defaults write com.team-recorder.menu-bar afterTranscriptCommand -string "$dst/notes-hook.sh"
for f in notes-hook.sh make-mom.sh check-values.sh; do cmp -s "$here/$f" "$dst/$f" && echo "OK   $f" || { echo "FAIL $f"; exit 1; }; done
echo "command: $(defaults read com.team-recorder.menu-bar afterTranscriptCommand)"
