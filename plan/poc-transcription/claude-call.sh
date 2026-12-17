#!/bin/bash
# Run: bash claude-call.sh <prompt-file> <out-file>  -> one Claude call (Sonnet, no tools, safe mode, clean environment).
# Login: the Keychain item named below when present (a long-lived token from `claude setup-token`), else the CLI's own login.
# On failure the last stderr line is a plain reason the app shows to the user; exit 1.
prompt="$1"; out="$2"
item="Team Recorder Claude token"
tok="${TR_CLAUDE_TOKEN_TEST-$(security find-generic-password -s "$item" -w 2>/dev/null)}"
err="$(mktemp)"
(
  h="$HOME"; u="$USER"
  for v in $(compgen -e); do unset "$v" 2>/dev/null; done
  export HOME="$h" USER="$u" PATH="/usr/bin:/bin:/usr/sbin:/sbin:$h/.local/bin:/opt/homebrew/bin:/usr/local/bin" CLAUDE_CODE_SAFE_MODE=1
  [ -n "$tok" ] && export CLAUDE_CODE_OAUTH_TOKEN="$tok"
  exec claude -p - --model sonnet --tools "" --strict-mcp-config
) < "$prompt" > "$out" 2> "$err"; st=$?
[ $st -eq 0 ] && [ -s "$out" ] && { rm -f "$err"; exit 0; }
msg="$(cat "$err" "$out" 2>/dev/null | tr '\n' ' ' | cut -c1-160)"; rm -f "$err"
case "$msg" in
  *uthenticat*|*OAuth*|*"/login"*|*"API key"*|*nvalid*token*|*401*) echo "Claude is signed out. Open Terminal, run claude, then /login." >&2;;
  *"command not found"*|*"No such file"*) echo "Claude Code is not installed on this Mac." >&2;;
  *) echo "Claude could not answer: ${msg:-no output}" >&2;;
esac
exit 1
