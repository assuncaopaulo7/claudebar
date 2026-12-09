import SwiftUI
import AppKit
import CoreText

enum Theme {
    static let bg = Color(red: 0.165, green: 0.145, blue: 0.133)        // #2A2522
    static let card = Color(red: 0.205, green: 0.183, blue: 0.168)
    static let track = Color(red: 0.235, green: 0.212, blue: 0.196)
    static let text = Color(red: 0.95, green: 0.93, blue: 0.90)
    static let secondary = Color(red: 0.62, green: 0.58, blue: 0.55)
    static let divider = Color.white.opacity(0.08)
    static let accent = Color(red: 0.89, green: 0.48, blue: 0.33)       // session orange
    static let amber = Color(red: 0.89, green: 0.65, blue: 0.29)
    static let red = Color(red: 0.88, green: 0.33, blue: 0.25)
    static let pill = Color(red: 0.33, green: 0.17, blue: 0.15)         // menu-bar pill brown

    // MARK: fonts — Anthropic Sans / Serif, the ones the Claude app uses.
    // Loaded at runtime from the installed Claude.app (nothing is copied); system fonts if it isn't there.

    private(set) static var hasClaudeFonts = false
    /// One family for the whole UI: Anthropic Serif (default, like Claude's replies) or Anthropic Sans.
    static var useSans = UserDefaults.standard.object(forKey: "fontSans") as? Bool ?? true   // Sans by default

    static func registerClaudeFonts() {
        let dir = URL(fileURLWithPath: "/Applications/Claude.app/Contents/Resources/fonts")
        for f in ["AnthropicSans-Romans-Variable-25x258.ttf", "AnthropicSerif-Romans-Variable-25x258.ttf"] {
            CTFontManagerRegisterFontsForURL(dir.appendingPathComponent(f) as CFURL, .process, nil)
        }
        hasClaudeFonts = NSFont(name: "AnthropicSansVariable-TextRegular", size: 12) != nil
    }

    private static func suffix(_ w: Font.Weight, heavy: String) -> String {
        switch w {
        case .ultraLight, .thin, .light: return "Light"
        case .medium: return "Medium"
        case .semibold: return "Semibold"
        case .bold: return "Bold"
        case .heavy, .black: return heavy
        default: return "Regular"
        }
    }

    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        if !useSans { return serifFace(size, weight) }
        return sansFace(size, weight)
    }

    static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        useSans ? sansFace(size, weight) : serifFace(size, weight)
    }

    private static func sansFace(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        guard hasClaudeFonts else { return .system(size: size, weight: weight) }
        return .custom("AnthropicSansVariable-Text" + suffix(weight, heavy: "Heavy"), fixedSize: size)
    }

    private static func serifFace(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        guard hasClaudeFonts else { return .system(size: size, weight: weight, design: .serif) }
        let cut = size >= 24 ? "Display" : "Text"
        return .custom("AnthropicSerifVariable-\(cut)" + suffix(weight, heavy: "Extrabold"), fixedSize: size)
    }

    static func level(_ p: Double) -> Color { p >= 85 ? red : (p >= 60 ? amber : accent) }
}

let ptBR = Locale(identifier: "en_US")

func fmt(_ n: Int) -> String {
    switch n {
    case 1_000_000_000...: return String(format: "%.1fB", Double(n) / 1e9)
    case 1_000_000...: return String(format: "%.1fM", Double(n) / 1e6)
    case 10_000...: return "\(n / 1000)k"
    case 1_000...: return String(format: "%.1fk", Double(n) / 1e3)
    default: return "\(n)"
    }
}

func durationText(_ secs: Int) -> String {
    let h = secs / 3600, m = (secs % 3600) / 60
    if h >= 24 { return "\(h / 24)d \(h % 24)h" }
    return h > 0 ? "\(h)h \(m)min" : "\(max(1, m))min"
}

/// "Reinicia em 2h 13min" for the short window; "Reinicia sáb., 22:00 (em 1d 7h)" for the weekly ones.
func resetText(_ d: Date, short: Bool) -> String {
    let secs = Int(d.timeIntervalSinceNow)
    if secs <= 0 { return "Resetting…" }
    if short { return "Resets in \(durationText(secs))" }
    let day = d.formatted(.dateTime.weekday(.abbreviated).locale(ptBR))
    let time = d.formatted(.dateTime.hour().minute().locale(ptBR))
    return "Resets \(day) at \(time)"
}

func agoText(_ d: Date) -> String {
    let s = Int(-d.timeIntervalSinceNow)
    if s < 45 { return "just now" }
    if s < 3600 { return "\(max(1, s / 60)) min ago" }
    return "\(s / 3600) h ago"
}

func prettyModel(_ id: String) -> String {
    let parts = id.replacingOccurrences(of: "claude-", with: "").split(separator: "-")
    guard let name = parts.first else { return id }
    let ver = parts.dropFirst().prefix { $0.count <= 2 }.joined(separator: ".")
    return name.capitalized + (ver.isEmpty ? "" : " \(ver)")
}
