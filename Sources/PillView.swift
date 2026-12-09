import SwiftUI

enum PillMode: Equatable { case compact, alert }

/// How the two limits are drawn in the menu bar.
enum PillStyle: String, CaseIterable, Identifiable {
    case bars, battery, text
    var id: String { rawValue }
    var title: String {
        switch self {
        case .bars: return "Bar"
        case .battery: return "Battery"
        case .text: return "Numbers"
        }
    }
}

let pillMascotTint = Color(red: 0.94, green: 0.36, blue: 0.25)

/// The menu-bar "island": a brown pill with the mascot and the 5h / 7d limits.
/// When Claude asks for permission it stretches out and says so.
struct PillView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        ZStack {
            Capsule(style: .continuous)
                // glass mode: no capsule, just the system-style highlight while the panel is open
                .fill(Glass.on ? Color.primary.opacity(model.panelOpen ? 0.14 : 0) : Theme.pill)
                .overlay(Capsule(style: .continuous).strokeBorder(Theme.accent.opacity(model.pillMode == .alert ? 0.9 : 0), lineWidth: 1))
            PillContent(model: model, mode: model.pillMode)
                .id("\(Theme.useSans)-\(model.pillStyle.rawValue)-\(Glass.on)")  // rebuild on font/style change
        }
        .frame(height: Pill.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PillContent: View {
    @ObservedObject var model: AppModel
    let mode: PillMode

    var body: some View {
        // Same metrics as Encore's pill (see Pill in Glass.swift). The width never changes:
        // the numbers always set it, and an alert slides in on top of them, in the same space.
        let h = Pill.height
        let alerting = mode == .alert
        HStack(spacing: 7) {
            MascotView(pixel: 2, mood: mood, tint: pillMascotTint)
                .frame(height: Pill.glyph)
            metrics(h)
                .opacity(alerting ? 0 : 1)
                .offset(y: alerting ? -h * 0.6 : 0)
                .blur(radius: alerting ? 2 : 0)
                .overlay(alignment: .leading) {
                    Text(alertText)
                        .font(Theme.sans(Pill.text + 0.5, .semibold))
                        .foregroundStyle(pillInk)
                        .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .opacity(alerting ? 1 : 0)
                        .offset(y: alerting ? 0 : h * 0.6)
                        .blur(radius: alerting ? 0 : 2)
                        .id(alertText)
                        .transition(.opacity)
                }
        }
        .padding(.leading, Pill.inset + 2).padding(.trailing, Pill.padding)
        .frame(height: h)
        .clipped()
        .fixedSize()
        .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                   ? .easeInOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.8), value: alerting)
        .animation(.easeInOut(duration: 0.25), value: alertText)
    }

    @ViewBuilder private func metrics(_ h: CGFloat) -> some View {
        let s = model.usage?.session?.percent, w = model.usage?.week?.percent
        HStack(spacing: 7) {
            switch model.pillStyle {
            case .bars:
                BarMetric(label: "5h", percent: s, h: h)
                BarMetric(label: "7d", percent: w, h: h)
            case .battery:
                BatteryMetric(label: "5h", percent: s, h: h)
                BatteryMetric(label: "7d", percent: w, h: h)
            case .text:
                TextMetric(label: "5h", percent: s, h: h)
                TextMetric(label: "7d", percent: w, h: h)
            }
        }
    }

    private var mood: MascotMood {
        guard mode == .alert else { return .idle }
        if !model.requests.isEmpty { return .ask }
        return model.noticeIsDone ? .done : .ask
    }

    /// Short on purpose: it has to fit where the numbers were.
    private var alertText: String {
        let n = model.requests.count
        if n > 1 { return "\(n) requests" }
        if let r = model.requests.first {
            return r.isQuestion ? "Question" : "Allow \(r.toolName)?"
        }
        return model.notice ?? "Needs you"
    }
}

struct Pulse: View {
    var size: CGFloat = 6
    @State private var on = false
    var body: some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: size, height: size)
            .scaleEffect(on ? 1.0 : 0.6)
            .opacity(on ? 1 : 0.5)
            .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever()) { on = true } }
    }
}


// MARK: - legible metric styles

private func pct(_ p: Double?) -> String { p.map { "\(Int($0.rounded()))%" } ?? "–" }

/// Pill-friendly level colour: cream when fine, amber/red when it gets tight.
/// Text colour in the pill: the bar's own colour in glass mode (like native menu-bar items), cream otherwise.
var pillInk: Color { Glass.on ? Color.primary : Theme.text }

func pillLevel(_ p: Double?) -> Color {
    guard let p else { return pillInk }
    return p >= 85 ? Color(red: 1.0, green: 0.45, blue: 0.38) : (p >= 60 ? Color(red: 1.0, green: 0.78, blue: 0.38) : pillInk)
}

/// "5h 28%" in big type, with a slim progress bar right under it.
struct BarMetric: View {
    let label: String
    let percent: Double?
    let h: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: h * 0.08) {
            HStack(alignment: .firstTextBaseline, spacing: h * 0.14) {
                Text(label).font(Theme.sans(h * 0.42, .semibold)).foregroundStyle(pillInk.opacity(0.75))
                Text(pct(percent)).font(Theme.sans(h * 0.56, .bold).monospacedDigit()).foregroundStyle(pillLevel(percent))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.2))
                    Capsule().fill(percent.map { $0 >= 60 ? pillLevel($0) : Theme.accent } ?? .clear)
                        .frame(width: max(3, g.size.width * min(1, (percent ?? 0) / 100)))
                }
            }
            .frame(height: max(3, h * 0.12))
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// A battery-style capsule filled up to the percentage, number on top.
struct BatteryMetric: View {
    let label: String
    let percent: Double?
    let h: CGFloat
    var body: some View {
        let bh = h * 0.68, bw = h * 1.75
        HStack(spacing: h * 0.16) {
            Text(label).font(Theme.sans(h * 0.44, .bold)).foregroundStyle(pillInk.opacity(0.8))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: bh * 0.32, style: .continuous).fill(Color.white.opacity(0.16))
                RoundedRectangle(cornerRadius: bh * 0.32, style: .continuous)
                    .fill(percent.map { $0 >= 60 ? pillLevel($0).opacity(0.85) : Theme.accent } ?? .clear)
                    .frame(width: max(bh * 0.5, bw * min(1, (percent ?? 0) / 100)))
                Text(pct(percent))
                    .font(Theme.sans(h * 0.46, .heavy).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 1, y: 0.5)
                    .frame(width: bw)
            }
            .frame(width: bw, height: bh)
        }
    }
}

/// Just "5h 28%" in large type.
struct TextMetric: View {
    let label: String
    let percent: Double?
    let h: CGFloat
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: h * 0.16) {
            Text(label).font(Theme.sans(h * 0.46, .semibold)).foregroundStyle(pillInk.opacity(0.7))
            Text(pct(percent)).font(Theme.sans(h * 0.6, .bold).monospacedDigit()).foregroundStyle(pillLevel(percent))
        }
    }
}
