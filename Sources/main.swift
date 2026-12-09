import AppKit
import SwiftUI

/// Hosting view that lets clicks fall through to the status-item button underneath.
final class PassthroughHostingView<V: View>: NSHostingView<V> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Transparent view that only reports the pointer entering and leaving (clicks pass through).
final class HoverView: NSView {
    var onHover: (Bool) -> Void = { _ in }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { onHover(true) }
    override func mouseExited(with e: NSEvent) { onHover(false) }
}

/// Borderless panel that can take clicks/keyboard when you click it, without activating the app.
final class DropPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private var panel: DropPanel!
    private var panelHost: NSHostingView<PanelView>!
    private let model = AppModel()
    private var clickMonitor: Any?
    private var pillHost: NSView?
    private var pillGlass: NSView?

    /// (Re)builds the pill and panel backgrounds: Liquid Glass or the system popover material.
    private func applyGlass() {
        pillGlass?.removeFromSuperview(); pillGlass = nil
        if let b = item.button, let host = pillHost,
           let g = Glass.pill(in: b.bounds, tint: NSColor(Theme.pill).withAlphaComponent(0.82)) {
            b.addSubview(g, positioned: .below, relativeTo: host)
            pillGlass = g
        }
        panelHost.removeFromSuperview()
        let bg = Glass.panel(panelHost, radius: 24, fallback: .popover)
        let tracker = HoverView(frame: bg.bounds)
        tracker.autoresizingMask = [.width, .height]
        tracker.onHover = { [weak self] in self?.panelHover($0) }
        bg.addSubview(tracker)
        panel.contentView = bg
        if panel.isVisible { layoutPanel() }
    }
    private var lengthTimer: Timer?
    private var lastMode: PillMode = .compact

    /// Clicking the app (Finder, Launchpad, Spotlight) while it runs: open the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        pinned = true; if !panel.isVisible { openPanel() }
        return false
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        // Only one ClaudeBar: a second copy asks the running one to show its panel, then quits.
        let me = NSRunningApplication.current
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "app.claudebar.menubar")
            .contains(where: { $0.processIdentifier != me.processIdentifier }) {
            DistributedNotificationCenter.default().postNotificationName(.init("local.claudebar.show"), object: nil, userInfo: nil, deliverImmediately: true)
            NSApp.terminate(nil)
            return
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("local.claudebar.show"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pinned = true; if self?.panel.isVisible == false { self?.openPanel() } }
        }
        Theme.registerClaudeFonts()
        item = NSStatusBar.system.statusItem(withLength: 80)
        if let b = item.button {
            // the real menu-bar height (taller than `thickness` on recent macOS)
            b.superview?.layoutSubtreeIfNeeded()
            if let h = b.window?.frame.height, h > 0 { model.barHeight = h }
            item.length = width(for: .compact)
            b.title = ""
            b.target = self
            b.action = #selector(toggle)
            let host = PassthroughHostingView(rootView: PillView(model: model))
            host.frame = b.bounds
            host.autoresizingMask = [.width, .height]
            b.addSubview(host)
            pillHost = host
            let hover = HoverView(frame: b.bounds)
            hover.autoresizingMask = [.width, .height]
            hover.onHover = { [weak self] in self?.pillHover($0) }
            b.addSubview(hover)
        }

        panelHost = NSHostingView(rootView: PanelView(model: model))
        panel = DropPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        applyGlass()
        model.onGlassChange = { [weak self] in self?.applyGlass() }

        model.onUpdate = { [weak self] in self?.update() }
        model.onRequestsArrived = { NSSound(named: "Glass")?.play() }
        model.onNotice = { NSSound(named: "Tink")?.play() }
        model.start()
        if !UserDefaults.standard.bool(forKey: "onboarded") || !model.integrationOn { showOnboarding() }
    }

    // MARK: onboarding window

    private var onboarding: NSWindow?

    func showOnboarding() {
        if let w = onboarding { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let view = OnboardingView(model: model) { [weak self] in
            UserDefaults.standard.set(true, forKey: "onboarded")
            self?.onboarding?.close()
            self?.onboarding = nil
        }
        let host = NSHostingView(rootView: view)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 430),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        let material = NSVisualEffectView()
        material.material = .underWindowBackground
        material.blendingMode = .behindWindow
        material.state = .active
        host.frame = material.bounds
        host.autoresizingMask = [.width, .height]
        material.addSubview(host)
        w.contentView = material
        w.center()
        onboarding = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: pill

    private func width(for mode: PillMode) -> CGFloat {
        let probe = NSHostingView(rootView: PillContent(model: model, mode: mode))
        return ceil(probe.fittingSize.width) + 2
    }

    private func update() {
        // The pill keeps one width (the numbers'); alerts swap in place, animated in SwiftUI.
        let mode: PillMode = (model.requests.isEmpty && model.notice == nil) ? .compact : .alert
        if mode != lastMode { lastMode = mode; model.pillMode = mode }
        if lengthTimer?.isValid != true {
            let w = width(for: .compact)
            if abs(item.length - w) > 0.5 { animateLength(to: w) }
        }
        if panel.isVisible { layoutPanel() }
    }

    private func animateLength(to target: CGFloat, after delay: TimeInterval = 0, done: (() -> Void)? = nil) {
        lengthTimer?.invalidate()
        let start = item.length
        let t0 = CACurrentMediaTime() + delay
        let dur = 0.5
        lengthTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                let p = max(0, min(1, (CACurrentMediaTime() - t0) / dur))
                // a soft spring: settles fast, overshoots ~4% once (reduced motion: plain ease-out)
                let e = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    ? 1 - pow(1 - p, 3)
                    : 1 - exp(-7 * p) * cos(7 * p)
                self.item.length = start + (target - start) * e
                if p >= 1 {
                    self.item.length = target
                    t.invalidate()
                    done?()
                }
            }
        }
    }

    // MARK: panel

    // Hover: opens almost at once on the pill, closes once the pointer has left the pill and the panel.
    // A click pins it open until you click elsewhere; a click on a pinned panel closes it.
    private var overPill = false, overPanel = false, pinned = false
    private var hoverWork: DispatchWorkItem?

    private func pillHover(_ inside: Bool) {
        overPill = inside
        if inside {
            guard !panel.isVisible else { hoverWork?.cancel(); return }
            schedule(0.03) { [weak self] in if self?.overPill == true { self?.openPanel() } }
        } else { scheduleClose() }
    }

    private func panelHover(_ inside: Bool) {
        overPanel = inside
        if inside { hoverWork?.cancel() } else { scheduleClose() }
    }

    private func scheduleClose() {
        guard !pinned, panel.isVisible || hoverWork != nil else { return }
        schedule(0.1) { [weak self] in
            guard let self, !self.overPill, !self.overPanel, !self.pinned else { return }
            self.closePanel()
        }
    }

    private func schedule(_ delay: TimeInterval, _ f: @escaping () -> Void) {
        hoverWork?.cancel()
        let w = DispatchWorkItem(block: f)
        hoverWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    @objc private func toggle() {
        hoverWork?.cancel()
        if panel.isVisible && pinned { closePanel(); return }
        pinned = true
        if !panel.isVisible { openPanel() }
    }

    private func openPanel() {
        guard !panel.isVisible else { return }
        model.clearNotice()
        model.panelOpen = true
        layoutPanel()
        panel.alphaValue = 0
        panel.orderFrontRegardless()      // shown without taking focus: a stray Return can't approve anything
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePanel() }
        }
        model.refreshIfStale()
    }

    private func closePanel() {
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        pinned = false
        model.panelOpen = false
        panel.orderOut(nil)
    }

    /// Place the panel under the pill, a little below the menu bar, kept on screen.
    private func layoutPanel() {
        guard let b = item.button, let bw = b.window else { return }
        let size = panelHost.fittingSize
        let anchor = bw.convertToScreen(b.convert(b.bounds, to: nil))
        let screen = bw.screen ?? NSScreen.main!
        let vis = screen.visibleFrame
        var x = anchor.midX - size.width / 2
        x = min(max(x, vis.minX + 8), vis.maxX - size.width - 8)
        let top = min(anchor.minY, vis.maxY) - 8
        var y = top - size.height
        if y < vis.minY + 8 { y = vis.minY + 8 }
        let frame = NSRect(x: x, y: y, width: size.width, height: size.height)
        if panel.isVisible && panel.frame.size != frame.size && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // grow or shrink from the top edge, smoothly
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
        panelHost.frame = NSRect(origin: .zero, size: size)
        panel.invalidateShadow()
    }
}

// MARK: - debug snapshot: `ClaudeBar --snapshot dir` writes pill.png, pill-alert.png, panel.png, panel-plain.png

@MainActor func render<V: View>(_ view: V, to path: String, light: Bool = false) async {
    let host = NSHostingView(rootView: view)
    host.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    let size = host.fittingSize
    host.frame = NSRect(origin: .zero, size: size)
    let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    win.contentView = host
    host.layoutSubtreeIfNeeded()
    try? await Task.sleep(nanoseconds: 400_000_000)
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    print("\(path) \(Int(size.width))x\(Int(size.height))")
}

@MainActor func snapshot(dir: String) async {
    Theme.registerClaudeFonts()
    let model = AppModel()
    model.barHeight = 30
    // use the cached numbers: snapshots must not spend API calls
    model.usage = UsageFetcher.loadCache()
    let bar = Color(white: 0.12)
    func w(_ m: PillMode) -> CGFloat { NSHostingView(rootView: PillContent(model: model, mode: m)).fittingSize.width + 2 }
    for st in PillStyle.allCases {
        model.pillStyle = st
        await render(PillView(model: model).frame(width: w(.compact), height: 30).padding(8).background(bar), to: "\(dir)/pill-\(st.rawValue).png")
    }
    UserDefaults.standard.removeObject(forKey: "pillStyle")   // snapshots must not change your preference
    let realUsage = model.usage
    model.integrationOn = false; model.usage = nil
    await render(OnboardingView(model: model) {}.background(Color(nsColor: .windowBackgroundColor)), to: "\(dir)/onb-1.png")
    model.integrationOn = true
    await render(OnboardingView(model: model) {}.background(Color(nsColor: .windowBackgroundColor)), to: "\(dir)/onb-2.png")
    model.usage = realUsage; model.launchAtLogin = true
    await render(OnboardingView(model: model) {}.background(Color(nsColor: .windowBackgroundColor)), to: "\(dir)/onb-3.png")
        model.requests = [PermissionRequest.sampleQuestion()]
    model.pillMode = .alert
    await render(PillView(model: model).frame(width: w(.alert), height: 30).padding(8).background(bar), to: "\(dir)/pill-question.png")
    await render(PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)), to: "\(dir)/panel-question.png")
    model.requests = [PermissionRequest.sample()]
    await render(PillView(model: model).frame(width: w(.alert), height: 30).padding(8).background(bar), to: "\(dir)/pill-alert.png")
    await render(PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)), to: "\(dir)/panel.png")
    model.requests = []
    await render(PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)), to: "\(dir)/panel-plain.png")
    await render(PanelView(model: model).background(Color(nsColor: .windowBackgroundColor)), to: "\(dir)/panel-light.png", light: true)
    // live font switch in the SAME view: both images must differ
    let live = NSHostingView(rootView: PanelView(model: model).padding(20).background(bar))
    live.frame = NSRect(origin: .zero, size: live.fittingSize)
    let lw = NSWindow(contentRect: live.frame, styleMask: .borderless, backing: .buffered, defer: false)
    lw.contentView = live
    let before = Theme.useSans
    for (i, sans) in [false, true].enumerated() {
        Theme.useSans = sans; model.objectWillChange.send()
        try? await Task.sleep(nanoseconds: 400_000_000)
        live.layoutSubtreeIfNeeded()
        let rep = live.bitmapImageRepForCachingDisplay(in: live.bounds)!
        live.cacheDisplay(in: live.bounds, to: rep)
        try? rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/live-\(i).png"))
    }
    Theme.useSans = before
}

// `ClaudeBar --install-integration` / `--uninstall-integration`: same as the switch in Ajustes (used by tests)
for (flag, on) in [("--install-integration", true), ("--uninstall-integration", false)] where CommandLine.arguments.contains(flag) {
    do { if on { try Integration.install() } else { try Integration.uninstall() }; print("ok, installed=\(Integration.isInstalled())"); exit(0) }
    catch { print("error: \(error.localizedDescription)"); exit(1) }
}

if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    let dir = CommandLine.arguments[i + 1]
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        Task { await snapshot(dir: dir); exit(0) }
        NSApplication.shared.run()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
