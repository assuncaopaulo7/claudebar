#!/bin/bash
# Removes ClaudeBar, its hook and its status line.
set -euo pipefail
dest="$HOME/.claude/claudebar"
pkill -x ClaudeBar 2>/dev/null || true
rm -rf "$HOME/Applications/ClaudeBar.app"
/usr/bin/python3 -I - "$HOME/.claude/settings.json" "$dest" <<'PY'
import json, os, sys
path, dest = sys.argv[1], sys.argv[2]
if not os.path.exists(path): sys.exit()
s = json.load(open(path))
pr = s.get("hooks", {}).get("PermissionRequest", [])
pr[:] = [e for e in pr if not any(dest in h.get("command", "") for h in e.get("hooks", []))]
if not pr: s.get("hooks", {}).pop("PermissionRequest", None)
if "hooks" in s and not s["hooks"]: s.pop("hooks")
if dest in s.get("statusLine", {}).get("command", ""): s.pop("statusLine")
json.dump(s, open(path, "w"), indent=2)
PY
rm -rf "$dest"
echo "✓ ClaudeBar removido"
