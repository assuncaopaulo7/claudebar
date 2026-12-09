import Foundation

/// Wires ClaudeBar into Claude Code, from inside the app (so a shared .app needs no install script):
/// - writes the hook and status-line scripts to ~/.claude/claudebar/
/// - adds a PermissionRequest hook (and a status line, if none is set) to ~/.claude/settings.json, after a backup
/// The hook never approves anything by itself: with ClaudeBar closed it prints nothing and Claude asks as usual.
enum Integration {
    static var home: URL {
        if let h = ProcessInfo.processInfo.environment["CLAUDEBAR_HOME"] { return URL(fileURLWithPath: h) }
        return FileManager.default.homeDirectoryForCurrentUser
    }
    static var dir: URL { home.appendingPathComponent(".claude/claudebar") }
    static var settingsFile: URL { home.appendingPathComponent(".claude/settings.json") }
    static var hookPath: String { dir.appendingPathComponent("permission-hook.sh").path }
    static var notifyPath: String { dir.appendingPathComponent("notify-hook.sh").path }
    static var statusPath: String { dir.appendingPathComponent("statusline.sh").path }

    static let hookScript = """
    #!/bin/bash
    # ClaudeBar — Claude Code PermissionRequest hook.
    # Sends the request to the ClaudeBar menu-bar app and waits for your answer there.
    # If ClaudeBar is not running, you pick "Answer in Claude", or it times out, this prints
    # nothing and Claude Code shows its normal prompt. It never approves anything by itself.
    out=$(curl -s --max-time 600 -X POST \\
      -H 'Content-Type: application/json' -H 'Expect:' \\
      --data-binary @- http://127.0.0.1:47823/permission 2>/dev/null) || exit 0
    [ -n "$out" ] && printf '%s' "$out"
    exit 0

    """

    static let notifyScript = """
    #!/bin/bash
    # ClaudeBar — Claude Code Stop / Notification hook. Tells the menu-bar app that Claude finished
    # or is waiting for you. Prints nothing and never blocks Claude.
    curl -s --max-time 2 -X POST -H 'Content-Type: application/json' -H 'Expect:' \\
      --data-binary @- http://127.0.0.1:47823/event >/dev/null 2>&1
    exit 0

    """

    static let statusScript = """
    #!/bin/bash
    # ClaudeBar — Claude Code status line. Saves the status JSON (with the plan's rate limits)
    # so the ClaudeBar menu-bar app can show them.
    dir="$HOME/.claude/claudebar"
    mkdir -p "$dir"
    tmp="$dir/.statusline.$$"
    cat > "$tmp" && mv -f "$tmp" "$dir/statusline.json"

    """

    static func isInstalled() -> Bool {
        guard let s = readSettings(),
              let entries = (s["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]] else { return false }
        return entries.contains { e in (e["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == hookPath } }
            && FileManager.default.isExecutableFile(atPath: hookPath)
    }

    /// Older installs only had the permission hook.
    static func needsUpgrade() -> Bool {
        guard isInstalled(), let hooks = readSettings()?["hooks"] as? [String: Any] else { return false }
        let has = (hooks["Stop"] as? [[String: Any]] ?? []).contains { e in (e["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == notifyPath } }
        return !has || !FileManager.default.isExecutableFile(atPath: notifyPath)
    }

    static func install() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (path, body) in [(hookPath, hookScript), (notifyPath, notifyScript), (statusPath, statusScript)] {
            try body.write(toFile: path, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }

        var s = try backupAndRead()
        var hooks = s["hooks"] as? [String: Any] ?? [:]
        var pr = hooks["PermissionRequest"] as? [[String: Any]] ?? []
        let ours = pr.contains { e in (e["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == hookPath } }
        if !ours {
            pr.append(["matcher": "*", "hooks": [["type": "command", "command": hookPath, "timeout": 600]]])
        }
        hooks["PermissionRequest"] = pr
        for event in ["Stop", "Notification"] {
            var list = hooks[event] as? [[String: Any]] ?? []
            if !list.contains(where: { e in (e["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == notifyPath } }) {
                list.append(["hooks": [["type": "command", "command": notifyPath, "timeout": 5]]])
            }
            hooks[event] = list
        }
        s["hooks"] = hooks
        if s["statusLine"] == nil {
            s["statusLine"] = ["type": "command", "command": statusPath]
        }
        try write(s)
    }

    static func uninstall() throws {
        var s = try backupAndRead()
        if var hooks = s["hooks"] as? [String: Any] {
            for event in ["PermissionRequest", "Stop", "Notification"] {
                guard var pr = hooks[event] as? [[String: Any]] else { continue }
                pr.removeAll { e in (e["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String)?.hasPrefix(dir.path) == true } }
                if pr.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = pr }
            }
            if hooks.isEmpty { s.removeValue(forKey: "hooks") } else { s["hooks"] = hooks }
        }
        if let sl = s["statusLine"] as? [String: Any], (sl["command"] as? String)?.hasPrefix(dir.path) == true {
            s.removeValue(forKey: "statusLine")
        }
        try write(s)
        try? FileManager.default.removeItem(atPath: hookPath)
        try? FileManager.default.removeItem(atPath: statusPath)
        try? FileManager.default.removeItem(atPath: notifyPath)
    }

    // MARK: settings.json

    private static func readSettings() -> [String: Any]? {
        guard let d = try? Data(contentsOf: settingsFile) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    /// Reads settings.json (empty if missing) and keeps a timestamped copy next to it first.
    private static func backupAndRead() throws -> [String: Any] {
        let fm = FileManager.default
        try fm.createDirectory(at: settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fm.fileExists(atPath: settingsFile.path) else { return [:] }
        let backup = settingsFile.path + ".bak-claudebar-\(Int(Date().timeIntervalSince1970))"
        try? fm.copyItem(atPath: settingsFile.path, toPath: backup)
        let d = try Data(contentsOf: settingsFile)
        guard let s = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            throw NSError(domain: "ClaudeBar", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "~/.claude/settings.json is not valid JSON, so it was left untouched."])
        }
        return s
    }

    private static func write(_ s: [String: Any]) throws {
        let d = try JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .withoutEscapingSlashes])
        try d.write(to: settingsFile, options: .atomic)
    }
}
