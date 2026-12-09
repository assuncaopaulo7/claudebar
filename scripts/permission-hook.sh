#!/bin/bash
# ClaudeBar — Claude Code PermissionRequest hook.
# Sends the permission request to the ClaudeBar menu-bar app and waits for your answer there.
# If ClaudeBar is not running, or you pick "Responder no Claude", or it times out, this prints
# nothing and Claude Code shows its normal permission prompt. It never approves anything by itself.
out=$(curl -s --max-time 600 -X POST \
  -H 'Content-Type: application/json' -H 'Expect:' \
  --data-binary @- http://127.0.0.1:47823/permission 2>/dev/null) || exit 0
[ -n "$out" ] && printf '%s' "$out"
exit 0
