import Foundation
import SwiftUI
import ServiceManagement
import AppKit

@MainActor
final class AppModel: ObservableObject {
    @Published var usage: UsageSnapshot?
    @Published var usageError: String?
    @Published var stats = LocalStats()
    @Published var requests: [PermissionRequest] = []
    @Published var loading = false
    @Published var serverError: String?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var pillMode: PillMode = .compact
    @Published var panelOpen = false
    /// Short message in the pill: "Claude finished", "Claude is waiting for you"…
    @Published var notice: String?
    var noticeIsDone: Bool { notice == "Done" }   // "Question" keeps the waving mascot
    var onNotice: (() -> Void)?
    private var noticeClear: DispatchWorkItem?
    @Published var integrationOn = Integration.isInstalled()
    @Published var integrationError: String?
    @Published var pillStyle: PillStyle = PillStyle(rawValue: UserDefaults.standard.string(forKey: "pillStyle") ?? "") ?? .text {
        didSet { UserDefaults.standard.set(pillStyle.rawValue, forKey: "pillStyle"); onUpdate?() }
    }
    @Published var barHeight: CGFloat = NSStatusBar.system.thickness
    @Published var nextRefresh = Date().addingTimeInterval(AppModel.interval)
    static let interval: TimeInterval = 180
    private var backoff: TimeInterval = 0

    let server = PermissionServer()
    var onRequestsArrived: (() -> Void)?
    var onUpdate: (() -> Void)?
    private var timer: Timer?
    private var bridgeWatcher: DispatchSourceFileSystemObject?

    func start() {
        server.onChange = { [weak self] reqs in
            guard let self else { return }
            let grew = reqs.count > self.requests.count
            self.requests = reqs
            self.onUpdate?()
            if grew { self.onRequestsArrived?() }
        }
        server.onEvent = { [weak self] e in self?.handleEvent(e) }
        if Integration.needsUpgrade() { try? Integration.install() }
        do { try server.start() } catch { serverError = "Couldn't open port \(PermissionServer.port): \(error.localizedDescription)" }

        usage = UsageFetcher.loadCache()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, Date() >= self.nextRefresh else { return }
                self.refresh()
            }
        }
        watchBridgeDir()
    }

    func refresh() {
        guard !loading else { return }
        loading = true
        nextRefresh = Date().addingTimeInterval(AppModel.interval)
        Task {
            let result = await UsageFetcher.fetch()
            let s = await Task.detached(priority: .utility) { LocalStatsReader.read() }.value
            switch result {
            case .success(let snap):
                usage = snap; usageError = nil; backoff = 0
            case .failure(UsageError.rateLimited):
                // keep the last values on screen and wait longer each time (5 → 10 → 15 min)
                backoff = min(max(300, backoff * 2), 900)
                nextRefresh = Date().addingTimeInterval(backoff)
                if usage == nil { usageError = UsageError.rateLimited.localizedDescription }
            case .failure(let err):
                if usage == nil { usageError = err.localizedDescription }
            }
            stats = s
            loading = false
            onUpdate?()
        }
    }

    /// Called when the panel opens: only refetch if the numbers are over a minute old and we're not backing off.
    func refreshIfStale() {
        guard backoff == 0 else { return }
        if let u = usage, -u.fetchedAt.timeIntervalSinceNow < 60 { return }
        refresh()
    }

    private func handleEvent(_ e: [String: Any]) {
        let project = (e["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        let text: String
        switch e["hook_event_name"] as? String {
        case "Stop":
            _ = project
            // A reply that ends by asking you something is a question, not just "done"
            text = Self.endsWithQuestion(e["transcript_path"] as? String) ? "Question" : "Done"
        case "Notification":
            let msg = (e["message"] as? String ?? "").lowercased()
            text = msg.contains("permission") ? "Permission?" : "Waiting"
        default: return
        }
        showNotice(text, for: text == "Question" ? 20 : 8)
    }

    /// Reads the end of the session transcript and checks the last turn: did Claude leave you a
    /// question (the app's next-step box, or a reply whose last line ends with "?")?
    nonisolated static func endsWithQuestion(_ path: String?) -> Bool {
        guard let path, let fh = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
        guard let data = try? fh.readToEnd(), let tail = String(data: data, encoding: .utf8) else { return false }
        var lastText: String?
        for line in tail.split(separator: "\n").reversed() {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["type"] as? String,
                  let content = (obj["message"] as? [String: Any])?["content"] else { continue }
            let items = content as? [[String: Any]] ?? []
            if type == "user" {
                // a real message from you (not a tool result) marks the start of the turn
                if content is String || items.contains(where: { $0["type"] as? String == "text" }) { break }
                continue
            }
            guard type == "assistant" else { continue }
            for item in items.reversed() {
                if item["type"] as? String == "tool_use", (item["name"] as? String)?.hasSuffix("wrap_up") == true,
                   let ask = (item["input"] as? [String: Any])?["ask"] as? String, !ask.isEmpty { return true }
                if lastText == nil, item["type"] as? String == "text", let t = item["text"] as? String,
                   !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lastText = t
                }
            }
        }
        guard let t = lastText?.trimmingCharacters(in: .whitespacesAndNewlines),
              let lastLine = t.split(separator: "\n").last else { return false }
        return lastLine.trimmingCharacters(in: .whitespaces).hasSuffix("?")
    }

    func showNotice(_ text: String, for secs: TimeInterval = 8) {
        notice = text
        onUpdate?(); onNotice?()
        noticeClear?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.clearNotice() }
        noticeClear = w
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    func clearNotice() {
        guard notice != nil else { return }
        notice = nil
        onUpdate?()
    }

    func answer(_ req: PermissionRequest, _ a: PermissionAnswer) {
        server.answer(req.id, a)
    }

    /// Opens Terminal running `claude auth login` (the sign-in itself happens in your browser).
    func openLogin() {
        guard let cli = UsageFetcher.claudeCLI() else {
            usageError = "Claude Code not found. Install it with: curl -fsSL https://claude.ai/install.sh | bash"
            return
        }
        let dir = UsageFetcher.bridgeFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("login.command")
        let quoted = "'" + cli.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let body = "#!/bin/bash\n\(quoted) auth login && echo && echo 'Done! You can close this window.'\n"
        try? body.write(to: script, atomically: true, encoding: .utf8)
        chmod(script.path, 0o755)
        NSWorkspace.shared.open(script)
        // Poll for the new login for a few minutes
        Task {
            for _ in 0..<36 {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if case .success(let snap) = await UsageFetcher.fetch(), snap.source.hasPrefix("API") {
                    usage = snap; usageError = nil; onUpdate?(); return
                }
            }
        }
    }

    var onGlassChange: (() -> Void)?
    func setGlass(_ on: Bool) {
        Glass.on = on
        objectWillChange.send()
        onGlassChange?()
    }

    func setGlassLevel(_ l: Glass.Level) {
        Glass.level = l
        objectWillChange.send()
        onGlassChange?()
    }

    func setSans(_ on: Bool) {
        Theme.useSans = on
        UserDefaults.standard.set(on, forKey: "fontSans")
        objectWillChange.send()
        onUpdate?()   // pill width changes with the font
    }

    /// Turn the Claude Code hook (approvals and questions in the bar) on or off.
    func setIntegration(_ on: Bool) {
        do {
            if on { try Integration.install() } else { try Integration.uninstall() }
            integrationError = nil
        } catch {
            integrationError = error.localizedDescription
        }
        integrationOn = Integration.isInstalled()
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            usageError = "Open at login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Re-read limits as soon as Claude Code rewrites the status-line bridge file.
    private func watchBridgeDir() {
        let dir = UsageFetcher.bridgeFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self, let snap = UsageFetcher.readBridge() else { return }
            // Prefer the API snapshot unless the bridge is newer
            if self.usage == nil || self.usage!.fetchedAt < snap.fetchedAt.addingTimeInterval(-5) || self.usage!.source == snap.source {
                self.usage = snap
                self.usageError = nil
                self.onUpdate?()
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        bridgeWatcher = src
    }
}
