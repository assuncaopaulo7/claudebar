# ClaudeBar

Your Claude limits in the macOS menu bar, and Claude Code's permission requests one click away.

<img src="docs/pill-text.png" height="23"> &nbsp; <img src="docs/pill-alert.png" height="23">

<img src="docs/panel.png" width="320">

- **Limits:** the 5-hour session and the weekly limit, with reset times.
- **Approvals:** when Claude Code asks for permission, the mascot waves and the pill says what it wants. Allow or deny from the menu bar, or answer Claude's multiple-choice questions there.
- **Done and waiting:** a short note when Claude finishes or is waiting for you.
- **Looks:** three number styles, Serif or Sans, optional Liquid Glass (macOS 26) with three transparency levels.

## Install

1. Download `ClaudeBar-1.0.dmg` from [Releases](../../releases/latest) and drag ClaudeBar to Applications.
2. Open it. The app isn't signed by Apple, so the first time macOS blocks it: go to **System Settings → Privacy & Security → Open Anyway**.
3. Follow the three steps in the setup window: turn on approvals, sign in to Claude, and choose whether it opens at login.

Needs macOS 13 or later and [Claude Code](https://claude.com/claude-code).

## How it works

- **Limits** come from your Claude Code sign-in (stored in the Keychain by Claude Code) and the same usage endpoint Claude Code uses.
- **Approvals** use a Claude Code `PermissionRequest` hook in `~/.claude/settings.json` (a backup is made first). The hook asks the app on `127.0.0.1` and waits for your answer. If ClaudeBar isn't running, or you pick "Answer in Claude", Claude asks as usual. It never approves anything by itself.
- Turning approvals off in Settings removes only ClaudeBar's own entries.

## Build from source

```bash
./build.sh        # universal app in build/ClaudeBar.app (Command Line Tools are enough, no Xcode)
./make-dmg.sh     # build/ClaudeBar-1.0.dmg
```

## Notes

Personal, unofficial project. Not affiliated with or endorsed by Anthropic. "Claude" is a trademark of Anthropic. The app uses the Anthropic fonts only if the Claude desktop app is installed; no fonts are included here.

MIT licensed.
