import AppKit

/// Liquid Glass (macOS 26+) for the menu-bar pill and the drop-down panel, with the
/// older materials as a fallback. Off by default; switchable in the app.
enum Glass {
    static var supported: Bool { if #available(macOS 26, *) { return true } else { return false } }
    static var on: Bool {
        // Apple HIG: with "Reduce transparency" on, fall back to opaque materials
        get { supported && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
              && (UserDefaults.standard.object(forKey: "liquidGlass") as? Bool ?? false) }
        set { UserDefaults.standard.set(newValue, forKey: "liquidGlass") }
    }

    /// How see-through the glass panels are (Apple's two variants, plus a frosted one for busy wallpapers).
    enum Level: String, CaseIterable {
        case clear, regular, frosted
        var title: String {
            switch self {
            case .clear: return "Clear"
            case .regular: return "Regular"
            case .frosted: return "Frosted"
            }
        }
    }
    static var level: Level {
        get { Level(rawValue: UserDefaults.standard.string(forKey: "glassLevel") ?? "") ?? .regular }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "glassLevel") }
    }

    /// Glass capsule placed under the pill's content in the status-item button (nil when glass is off).
    static func pill(in bounds: NSRect, tint: NSColor) -> NSView? {
        // Native macOS 26 menu-bar items have no backdrop; the pills draw their own highlight instead.
        guard false, #available(macOS 26, *) else { return nil }
        let g = NSGlassEffectView(frame: NSRect(x: 0, y: (bounds.height - Pill.height) / 2, width: bounds.width, height: Pill.height))
        g.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        g.cornerRadius = Pill.height / 2
        g.tintColor = tint
        return g
    }

    /// The panel's background with `content` inside it: glass, or the given system material.
    static func panel(_ content: NSView, radius: CGFloat, fallback: NSVisualEffectView.Material, dark: Bool = false) -> NSView {
        content.autoresizingMask = [.width, .height]
        if on, #available(macOS 26, *) {
            let g = NSGlassEffectView()
            g.cornerRadius = radius
            switch level {
            case .clear:
                g.style = .clear
                // Apple HIG: clear glass needs a dimming layer for legibility (lighter than their 35%: text sits on it)
                g.tintColor = NSColor.black.withAlphaComponent(0.2)
            case .regular:
                g.style = .regular
            case .frosted:
                g.style = .regular
                g.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.6)
            }
            g.contentView = content
            if dark { g.appearance = NSAppearance(named: .darkAqua) }
            return g
        }
        let m = NSVisualEffectView()
        m.material = fallback
        m.blendingMode = .behindWindow
        m.state = .active
        if dark { m.appearance = NSAppearance(named: .darkAqua) }
        m.wantsLayer = true
        m.layer?.cornerRadius = radius
        m.layer?.masksToBounds = true
        m.addSubview(content)
        return m
    }
}

/// Shared menu-bar pill metrics, the same in ClaudeBar and Encore.
enum Pill {
    static let height: CGFloat = 22      // native menu-bar items are about this tall
    static let glyph: CGFloat = 16       // mascot / album cover
    static let inset: CGFloat = 3        // glyph to the pill's left edge
    static let padding: CGFloat = 9      // text to the pill's right edge
    static let text: CGFloat = 12
}
