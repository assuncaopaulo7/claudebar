#!/bin/bash
# ClaudeBar — Claude Code status line. Saves the status JSON (which carries the plan's
# 5-hour and weekly rate limits) so the ClaudeBar menu-bar app can show them.
dir="$HOME/.claude/claudebar"
mkdir -p "$dir"
tmp="$dir/.statusline.$$"
cat > "$tmp" && mv -f "$tmp" "$dir/statusline.json"
