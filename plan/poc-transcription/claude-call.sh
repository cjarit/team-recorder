#!/bin/bash
# Run: bash claude-call.sh <prompt-file> <out-file>  -> one Claude call (Sonnet, no tools, safe mode, clean environment).
# Login: the Keychain item named below when present (a long-lived token from `claude setup-token`); if that is refused, or absent,
# the CLI's own login. TR_CLAUDE_NO_FALLBACK=1 uses the saved token only (the installer's check).
# On failure the last stderr line is a plain reason the app shows to the user; exit 1.
prompt="$1"; out="$2"
item="Team Recorder Claude token"
tok="${TR_CLAUDE_TOKEN_TEST-$(security find-generic-password -s "$item" -w 2>/dev/null)}"
tok="$(printf %s "$tok" | tr -d '[:space:]')"
err="$(mktemp)"
call() {
  (
    h="$HOME"; u="$USER"; t="$1"
    for v in $(compgen -e); do unset "$v" 2>/dev/null; done
    export HOME="$h" USER="$u" PATH="/usr/bin:/bin:/usr/sbin:/sbin:$h/.local/bin:/opt/homebrew/bin:/usr/local/bin" CLAUDE_CODE_SAFE_MODE=1
    [ -n "$t" ] && export CLAUDE_CODE_OAUTH_TOKEN="$t"
    exec claude -p - --model sonnet --tools "" --strict-mcp-config
  ) < "$prompt" > "$out" 2> "$err"
  [ $? -eq 0 ] && [ -s "$out" ] && return 0
  msg="$(cat "$err" "$out" 2>/dev/null | tr '\n' ' ' | cut -c1-160)"
  case "$msg" in *uthenticat*|*OAuth*|*"/login"*|*"API key"*|*nvalid*token*|*401*) return 2;; esac
  return 1
}
call "$tok"; st=$?
used="$tok"
if [ $st -eq 2 ] && [ -n "$tok" ] && [ -z "${TR_CLAUDE_NO_FALLBACK:-}" ]; then call ""; st=$?; used=""; fi
rm -f "$err"
[ $st -eq 0 ] && exit 0
case "$st:$msg" in
  2:*) if [ -n "$tok" ]; then echo "Claude refused the saved token (Keychain: $item) and the Terminal login. Run claude, then /login." >&2
       else echo "Claude is signed out. Open Terminal, run claude, then /login." >&2; fi;;
  *"command not found"*|*"No such file"*) echo "Claude Code is not installed on this Mac." >&2;;
  *) echo "Claude could not answer: ${msg:-no output}" >&2;;
esac
exit 1
