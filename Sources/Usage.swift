import Foundation

struct LimitWindow: Identifiable, Equatable, Codable {
    let id: String          // five_hour, seven_day, seven_day_opus, ...
    let percent: Double     // 0...100
    let resetsAt: Date?

    var title: String {
        switch id {
        case "five_hour": return "Current session"
        case "seven_day": return "Weekly, all models"
        case "seven_day_opus": return "Weekly, Opus"
        case "seven_day_sonnet": return "Weekly, Sonnet"
        case "seven_day_oauth_apps": return "Weekly, connected apps"
        case "seven_day_cowork": return "Weekly, Cowork"
        default:
            return id.replacingOccurrences(of: "seven_day_", with: "Weekly, ")
                .replacingOccurrences(of: "_", with: " ")
        }
    }
    var order: Int {
        switch id { case "five_hour": return 0; case "seven_day": return 1; default: return 2 }
    }
}

struct ExtraUsage: Equatable, Codable {
    let enabled: Bool
    let usedCredits: Double?   // in cents
    let monthlyLimit: Double?  // in cents
    let percent: Double?
}

struct UsageSnapshot: Equatable, Codable {
    var windows: [LimitWindow]
    var extra: ExtraUsage?
    var source: String
    var fetchedAt: Date
    var plan: String?

    var session: LimitWindow? { windows.first { $0.id == "five_hour" } }
    var week: LimitWindow? { windows.first { $0.id == "seven_day" } }
}

enum UsageError: LocalizedError {
    case noSource, rateLimited
    var errorDescription: String? {
        switch self {
        case .noSource:
            return "To see your limits, sign in to Claude Code once (button below). After that ClaudeBar reads and renews them on its own."
        case .rateLimited:
            return "The usage API asked for a pause (too many requests). ClaudeBar will try again in a few minutes."
        }
    }
}

/// Reads plan limits from two places, freshest first:
/// 1. The Claude Code CLI login in the Keychain → GET /api/oauth/usage (only if you logged in with `claude` in a terminal).
/// 2. The status-line bridge file Claude Code fills on each turn (~/.claude/claudebar/statusline.json).
enum UsageFetcher {
    static let bridgeFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/claudebar/statusline.json")

    static let cacheFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/claudebar/usage-cache.json")

    static func fetch() async -> Result<UsageSnapshot, Error> {
        do {
            if let snap = try await fetchFromAPI() { saveCache(snap); return .success(snap) }
        } catch UsageError.rateLimited {
            return .failure(UsageError.rateLimited)
        } catch {}
        if let snap = readBridge() { return .success(snap) }
        return .failure(UsageError.noSource)
    }

    /// Last good API answer, so a restart or a 429 doesn't leave the bar empty.
    static func loadCache() -> UsageSnapshot? {
        guard let d = try? Data(contentsOf: cacheFile) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(UsageSnapshot.self, from: d)
    }

    private static func saveCache(_ s: UsageSnapshot) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        try? FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? enc.encode(s).write(to: cacheFile, options: .atomic)
    }

    // MARK: Keychain + API

    /// Claude Code CLI: a standalone install, or the copy bundled inside the Claude desktop app.
    static func claudeCLI() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for p in ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        where FileManager.default.isExecutableFile(atPath: p) { return p }
        let base = "\(home)/Library/Application Support/Claude/claude-code"
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        for v in versions {
            for h in (try? FileManager.default.contentsOfDirectory(atPath: "\(base)/\(v)")) ?? [] {
                let p = "\(base)/\(v)/\(h)/claude.app/Contents/MacOS/claude"
                if FileManager.default.isExecutableFile(atPath: p) { return p }
            }
        }
        return nil
    }

    /// Renews an expired access token in the Keychain. `claude auth status` no longer does that in
    /// recent Claude Code versions, so if the token is still expired we send one tiny Haiku prompt
    /// (only happens about every 8 hours, when the token runs out).
    private static func refreshViaCLI() {
        guard let cli = claudeCLI() else { return }
        run(cli, ["auth", "status"], timeout: 20)
        if readKeychain()?.expired == false { return }
        run(cli, ["-p", "--model", "haiku", "--max-turns", "1", "Reply with: ok"], timeout: 60)
    }

    private static func run(_ cli: String, _ args: [String], timeout: TimeInterval) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cli)
        p.arguments = args
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(100_000) }
        if p.isRunning { p.terminate() }
    }

    private static func keychainOAuth() -> (token: String, plan: String?)? {
        if let r = readKeychain(), !r.expired { return (r.token, r.plan) }
        guard readKeychain() != nil else { return nil }   // never logged in: nothing to renew
        refreshViaCLI()
        if let r = readKeychain(), !r.expired { return (r.token, r.plan) }
        return nil
    }

    private static func readKeychain() -> (token: String, plan: String?, expired: Bool)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = obj["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String else { return nil }
        let exp = UsageFetcher.num(oauth["expiresAt"]) ?? .infinity
        return (token, oauth["subscriptionType"] as? String, exp / 1000 < Date().timeIntervalSince1970 + 60)
    }

    private static func fetchFromAPI(retried: Bool = false) async throws -> UsageSnapshot? {
        guard let (token, plan) = keychainOAuth() else { return nil }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        if (resp as? HTTPURLResponse)?.statusCode == 429 { throw UsageError.rateLimited }
        if (resp as? HTTPURLResponse)?.statusCode == 401 && !retried {
            // token revoked or expired early: renew it and try once more
            await Task.detached(priority: .utility) { refreshViaCLI() }.value
            return try await fetchFromAPI(retried: true)
        }
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        var windows: [LimitWindow] = []
        var extra: ExtraUsage?
        for (key, value) in obj {
            guard let d = value as? [String: Any] else { continue }
            if key == "extra_usage" {
                extra = ExtraUsage(enabled: d["is_enabled"] as? Bool ?? false,
                                   usedCredits: num(d["used_credits"]),
                                   monthlyLimit: num(d["monthly_limit"]),
                                   percent: num(d["utilization"]))
            } else if let u = num(d["utilization"]) {
                windows.append(LimitWindow(id: key, percent: u, resetsAt: date(d["resets_at"])))
            }
        }
        guard !windows.isEmpty else { return nil }
        windows.sort { ($0.order, $0.id) < ($1.order, $1.id) }
        return UsageSnapshot(windows: windows, extra: extra, source: "API (Claude Code sign-in)", fetchedAt: Date(), plan: plan)
    }

    // MARK: Status-line bridge

    static func readBridge() -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: bridgeFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rl = obj["rate_limits"] as? [String: Any] else { return nil }
        var windows: [LimitWindow] = []
        for (key, value) in rl {
            guard let d = value as? [String: Any],
                  let u = num(d["used_percentage"]) ?? num(d["utilization"]) else { continue }
            windows.append(LimitWindow(id: key, percent: u, resetsAt: date(d["resets_at"])))
        }
        guard !windows.isEmpty else { return nil }
        windows.sort { ($0.order, $0.id) < ($1.order, $1.id) }
        let mtime = (try? FileManager.default.attributesOfItem(atPath: bridgeFile.path)[.modificationDate] as? Date) ?? Date()
        return UsageSnapshot(windows: windows, extra: nil, source: "last Claude Code conversation", fetchedAt: mtime, plan: nil)
    }

    // MARK: helpers

    static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func date(_ v: Any?) -> Date? {
        if let s = v as? String {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = f.date(from: s) { return d }
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: s)
        }
        if var t = num(v) {
            if t > 10_000_000_000 { t /= 1000 } // milliseconds
            return Date(timeIntervalSince1970: t)
        }
        return nil
    }
}
