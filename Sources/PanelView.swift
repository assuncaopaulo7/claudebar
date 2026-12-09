import SwiftUI
import AppKit

// Type scale (pt): 11 caption · 13 body · 15 title · 34 figure. Spacing on a 4pt grid.
private enum T {
    static func caption(_ w: Font.Weight = .regular) -> Font { Theme.sans(11, w) }
    static func body(_ w: Font.Weight = .regular) -> Font { Theme.sans(13, w) }
    static func title(_ w: Font.Weight = .semibold) -> Font { Theme.sans(15, w) }
    static func figure() -> Font { Theme.serif(34, .semibold) }
}

/// The dropdown panel. Sits on the system popover material, so it reads as a Mac utility
/// and follows light/dark mode. One loud thing: the session figure.
struct PanelView: View {
    @ObservedObject var model: AppModel
    @State private var showSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 16)

            if showSettings {
                SettingsView(model: model)
            } else {
                content
            }
        }
        .id(Theme.useSans)   // rebuild every child (big numbers included) when the font changes
        .padding(16)
        .frame(width: 320)
    }

    private var header: some View {
        HStack(spacing: 8) {
            MascotView(pixel: 2, tint: pillMascotTint)
            Text(showSettings ? "Settings" : "Claude").font(T.title())
            if !showSettings, let plan = model.usage?.plan {
                Text(plan.capitalized).font(T.caption()).foregroundStyle(.secondary)
            }
            Spacer()
            if showSettings {
                Button("Done") { showSettings = false }.buttonStyle(LinkLike())
            } else {
                Button { model.refresh() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium))
                        .rotationEffect(.degrees(model.loading ? 360 : 0))
                        .animation(model.loading ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: model.loading)
                }
                .buttonStyle(LinkLike())
                .help("Refresh now")
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let err = model.serverError {
            Text(err).font(T.caption()).foregroundStyle(.red).padding(.bottom, 12)
        }

        if !model.integrationOn {
            SetupBlock(model: model).padding(.bottom, 20)
        }

        if !model.requests.isEmpty {
            VStack(spacing: 8) {
                ForEach(model.requests) { r in
                    if r.isQuestion { QuestionCard(req: r, model: model) } else { PermissionCard(req: r, model: model) }
                }
            }
            .padding(.bottom, 20)
        }

        if let u = model.usage {
            if let s = u.session { SessionBlock(window: s).padding(.bottom, 20) }
            VStack(alignment: .leading, spacing: 16) {
                ForEach(u.windows.filter { $0.id != "five_hour" }) { WindowRow(window: $0) }
                if let extra = u.extra, extra.enabled, let used = extra.usedCredits, let lim = extra.monthlyLimit, lim > 0 {
                    WindowRow(window: LimitWindow(id: "extra", percent: used / lim * 100, resetsAt: nil),
                              title: "Extra credits",
                              note: String(format: "$%.2f of $%.0f this month", used / 100, lim / 100))
                }
            }
        } else {
            LoginBlock(model: model)
        }

        HStack {
            if let u = model.usage {
                TimelineView(.periodic(from: .now, by: 30)) { _ in Text("Updated \(agoText(u.fetchedAt))") }
            }
            Spacer()
            Button("Settings") { showSettings = true }.buttonStyle(LinkLike())
        }
        .font(T.caption())
        .foregroundStyle(.secondary)
        .padding(.top, 20)
    }
}

// MARK: - limits

/// Colour carries meaning only: the session bar is Claude orange, everything turns red from 80%.
private func warn(_ p: Double) -> Bool { p >= 80 }

struct SessionBlock: View {
    let window: LimitWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Current session").font(T.body()).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(Int(window.percent.rounded()))").font(T.figure()).monospacedDigit()
                Text("%").font(Theme.serif(20, .regular)).foregroundStyle(.secondary)
            }
            .foregroundStyle(warn(window.percent) ? Color.red : Color.primary)
            Bar(value: window.percent / 100, color: warn(window.percent) ? .red : Theme.accent, height: 6)
            if let r = window.resetsAt {
                Text(resetText(r, short: true)).font(T.caption()).foregroundStyle(.secondary)
            }
        }
    }
}

struct WindowRow: View {
    let window: LimitWindow
    var title: String? = nil
    var note: String? = nil
    var body: some View {
        let hot = warn(window.percent)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title ?? window.title).font(T.body())
                Spacer()
                Text("\(Int(window.percent.rounded()))%").font(T.body(.medium)).monospacedDigit()
                    .foregroundStyle(hot ? Color.red : Color.primary)
            }
            Bar(value: window.percent / 100, color: hot ? .red : Color.primary.opacity(0.45), height: 4)
            if let n = note ?? window.resetsAt.map({ resetText($0, short: false) }) {
                Text(n).font(T.caption()).foregroundStyle(.secondary)
            }
        }
    }
}

struct Bar: View {
    let value: Double
    let color: Color
    var height: CGFloat = 4
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(color).frame(width: max(height, g.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: height)
    }
}

struct LoginBlock: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.usageError ?? "Loading limits…")
                .font(T.body()).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.usageError != nil {
                Button("Sign in to Claude Code") { model.openLogin() }.buttonStyle(ActionButton(primary: true))
            }
        }
    }
}

/// First run on a new Mac: offer to connect ClaudeBar to Claude Code.
struct SetupBlock: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Approve requests from the menu bar").font(T.title())
            Text("To get Claude's permission requests and questions here, ClaudeBar adds a hook to Claude Code (in ~/.claude/settings.json, backed up first). With ClaudeBar closed, everything works as before.")
                .font(T.caption()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = model.integrationError {
                Text(e).font(T.caption()).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Button("Turn on") { model.setIntegration(true) }.buttonStyle(ActionButton(primary: true)).padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - settings (inside the panel, out of the way of the numbers)

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Row("Menu bar") {
                Picker("", selection: Binding(get: { model.pillStyle }, set: { model.pillStyle = $0 })) {
                    ForEach(PillStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            Row("Font") {
                Picker("", selection: Binding(get: { Theme.useSans }, set: { model.setSans($0) })) {
                    Text("Serif").tag(false)
                    Text("Sans").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            if Glass.supported {
                Toggle("Liquid Glass", isOn: Binding(get: { Glass.on }, set: { model.setGlass($0) }))
                    .toggleStyle(.switch).controlSize(.small).font(T.body())
                if Glass.on {
                    Row("Transparency") {
                        Picker("", selection: Binding(get: { Glass.level }, set: { model.setGlassLevel($0) })) {
                            ForEach(Glass.Level.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                }
            }
            Toggle("Approve Claude requests from the menu bar", isOn: Binding(get: { model.integrationOn }, set: { model.setIntegration($0) }))
                .toggleStyle(.switch).controlSize(.small).font(T.body())
            Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                .toggleStyle(.switch).controlSize(.small).font(T.body())

            HStack {
                Button("View usage on claude.ai") { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!) }
                    .buttonStyle(LinkLike())
                Spacer()
                Button("Quit ClaudeBar") { NSApp.terminate(nil) }.buttonStyle(LinkLike())
            }
            .padding(.top, 4)
        }
    }

    private struct Row<C: View>: View {
        let label: String
        let control: C
        init(_ label: String, @ViewBuilder control: () -> C) { self.label = label; self.control = control() }
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(T.caption()).foregroundStyle(.secondary)
                control
            }
        }
    }
}

// MARK: - permission card

struct Countdown: View {
    let deadline: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let s = max(0, Int(deadline.timeIntervalSince(ctx.date)))
            Text("\(s / 60):\(String(format: "%02d", s % 60))")
                .font(T.caption()).monospacedDigit().foregroundStyle(.secondary)
                .help("If you don't answer by then, the request goes back to the Claude window")
        }
    }
}

struct PermissionCard: View {
    let req: PermissionRequest
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Allow \(req.toolName)?").font(T.title())
                Spacer()
                Countdown(deadline: req.deadline)
            }
            if let p = req.project {
                Text("in \(p)").font(T.caption()).foregroundStyle(.secondary).padding(.top, -6)
            }
            Text(req.summary)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(8)
                .textSelection(.enabled)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
            if let d = req.detail, !d.isEmpty {
                Text(d).font(T.caption()).foregroundStyle(.secondary).lineLimit(3)
            }
            HStack(spacing: 8) {
                Button("Answer in Claude") { model.answer(req, .askInClaude) }.buttonStyle(LinkLike())
                Spacer()
                Button("Deny") { model.answer(req, .deny) }.buttonStyle(ActionButton(primary: false))
                Button("Allow") { model.answer(req, .allow) }.buttonStyle(ActionButton(primary: true))
            }
            .padding(.top, 2)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - question card (AskUserQuestion)

struct QuestionCard: View {
    let req: PermissionRequest
    @ObservedObject var model: AppModel
    @State private var picked: [Int: Set<Int>] = [:]

    private var complete: Bool { req.questions.allSatisfy { !(picked[$0.id] ?? []).isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(req.questions) { q in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(q.question).font(T.title()).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if q.id == req.questions.first?.id { Countdown(deadline: req.deadline) }
                    }
                    if q.multiSelect {
                        Text("Choose one or more").font(T.caption()).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 2) {
                        ForEach(q.options) { o in
                            OptionRow(option: o, multi: q.multiSelect,
                                      on: picked[q.id, default: []].contains(o.id)) { toggle(q, o.id) }
                        }
                    }
                    .padding(.top, 2)
                }
            }
            HStack(spacing: 8) {
                Button("Answer in Claude") { model.answer(req, .askInClaude) }.buttonStyle(LinkLike())
                Spacer()
                Button("Send answer") { send() }
                    .buttonStyle(ActionButton(primary: true))
                    .disabled(!complete)
                    .opacity(complete ? 1 : 0.4)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func toggle(_ q: Question, _ o: Int) {
        var set = picked[q.id, default: []]
        if q.multiSelect { if set.contains(o) { set.remove(o) } else { set.insert(o) } } else { set = [o] }
        picked[q.id] = set
    }

    private func send() {
        var answers: [String: String] = [:]
        for q in req.questions {
            let labels = q.options.filter { picked[q.id, default: []].contains($0.id) }.map(\.label)
            answers[q.question] = labels.joined(separator: ", ")
        }
        model.answer(req, .answers(answers))
    }
}

private struct OptionRow: View {
    let option: Question.Option
    let multi: Bool
    let on: Bool
    let tap: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: tap) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: multi ? (on ? "checkmark.square.fill" : "square") : (on ? "circle.inset.filled" : "circle"))
                    .font(.system(size: 12))
                    .foregroundStyle(on ? Theme.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label).font(T.body(on ? .semibold : .regular))
                    if let d = option.description, !d.isEmpty {
                        Text(d).font(T.caption()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(on ? Theme.accent.opacity(0.14) : (hover ? Color.primary.opacity(0.05) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - button styles (same look whether or not the panel is key)

struct ActionButton: ButtonStyle {
    let primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(T.body(.medium))
            .lineLimit(1).fixedSize()
            .foregroundStyle(primary ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(primary ? Theme.accent : Color.primary.opacity(0.1)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

/// Text-only button, like a link in a native popover.
struct LinkLike: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(T.caption(.medium))
            .lineLimit(1).fixedSize()
            .foregroundStyle(.secondary)
            .opacity(configuration.isPressed ? 0.5 : 1)
            .contentShape(Rectangle())
    }
}
