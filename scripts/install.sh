#!/bin/bash
# Installs ClaudeBar.app into ~/Applications and wires the Claude Code hook + status line.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
dest="$HOME/.claude/claudebar"
mkdir -p "$dest" "$HOME/Applications"
install -m 755 "$here/scripts/permission-hook.sh" "$dest/permission-hook.sh"
install -m 755 "$here/scripts/statusline.sh" "$dest/statusline.sh"
pkill -x ClaudeBar 2>/dev/null || true
rm -rf "$HOME/Applications/ClaudeBar.app"
cp -R "$here/build/ClaudeBar.app" "$HOME/Applications/ClaudeBar.app"

/usr/bin/python3 -I - "$HOME/.claude/settings.json" "$dest" <<'PY'
import json, os, shutil, sys, time
path, dest = sys.argv[1], sys.argv[2]
s = {}
if os.path.exists(path):
    shutil.copy(path, f"{path}.bak-claudebar-{int(time.time())}")
    with open(path) as f: s = json.load(f)
hook_cmd = f"{dest}/permission-hook.sh"
hooks = s.setdefault("hooks", {})
pr = hooks.setdefault("PermissionRequest", [])
if not any(h.get("command") == hook_cmd for e in pr for h in e.get("hooks", [])):
    pr.append({"matcher": "*", "hooks": [{"type": "command", "command": hook_cmd, "timeout": 600}]})
sl = s.get("statusLine")
if sl and f"{dest}/statusline.sh" not in sl.get("command", ""):
    print("! Você já tem um statusLine próprio; não mexi nele. Os limites virão só da API.")
else:
    s["statusLine"] = {"type": "command", "command": f"{dest}/statusline.sh"}
tmp = path + ".tmp"
with open(tmp, "w") as f: json.dump(s, f, indent=2); f.write("\n")
os.replace(tmp, path)
print("✓ ~/.claude/settings.json atualizado (backup .bak-claudebar-*)")
PY
open "$HOME/Applications/ClaudeBar.app"
echo "✓ ClaudeBar instalado em ~/Applications e aberto"
