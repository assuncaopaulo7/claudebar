import SwiftUI
import AppKit

/// First-launch window: three real steps, each one ticks itself off when it actually happens.
struct OnboardingView: View {
    @ObservedObject var model: AppModel
    var close: () -> Void

    private enum Step: Int, CaseIterable { case approvals, login, startup }
    @State private var skippedStartup = false

    private var loggedIn: Bool { model.usage?.source.hasPrefix("API") == true }
    private func done(_ s: Step) -> Bool {
        switch s {
        case .approvals: return model.integrationOn
        case .login: return loggedIn
        case .startup: return model.launchAtLogin || skippedStartup
        }
    }
    private var current: Step? { Step.allCases.first { !done($0) } }
    private var finished: Bool { current == nil }

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(spacing: 14) {
                MascotView(pixel: 9, alert: finished, tint: pillMascotTint)
                    .frame(width: 90, height: 90)
                if finished {
                    PillPreview(model: model).transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 190)
            .padding(.top, 18)

            VStack(alignment: .leading, spacing: 0) {
                Text(finished ? "All set" : "Let's set up ClaudeBar")
                    .font(Theme.serif(22, .semibold))
                    .padding(.bottom, 6)
                Text(finished
                     ? "Your limits are in the menu bar. When Claude needs you, the pill expands."
                     : "Three steps and it starts showing your limits and Claude's requests.")
                    .font(Theme.sans(13)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 20)

                VStack(alignment: .leading, spacing: 4) {
                    StepRow(n: 1, title: "Approve requests from the menu bar",
                            detail: "Adds a hook to Claude Code (~/.claude/settings.json, backed up first). With ClaudeBar closed, nothing changes.",
                            state: state(.approvals), error: model.integrationError) {
                        Button("Turn on") { withAnimation(.spring(duration: 0.35)) { model.setIntegration(true) } }
                            .buttonStyle(ActionButton(primary: true))
                    }
                    StepRow(n: 2, title: "Sign in to your Claude account",
                            detail: "Opens Terminal and your browser to sign in. This is how ClaudeBar reads your limits.",
                            state: state(.login), error: nil) {
                        Button("Sign in") { model.openLogin() }.buttonStyle(ActionButton(primary: true))
                    }
                    StepRow(n: 3, title: "Open at login",
                            detail: "So it's always in your menu bar.",
                            state: state(.startup), error: nil) {
                        HStack(spacing: 8) {
                            Button("Turn on") { withAnimation(.spring(duration: 0.35)) { model.setLaunchAtLogin(true) } }
                                .buttonStyle(ActionButton(primary: true))
                            Button("Not now") { withAnimation(.spring(duration: 0.35)) { skippedStartup = true } }
                                .buttonStyle(ActionButton(primary: false))
                        }
                    }
                }

                Spacer(minLength: 20)
                HStack {
                    Spacer()
                    Button(finished ? "Get started" : "Later") { close() }
                        .buttonStyle(ActionButton(primary: finished))
                        .keyboardShortcut(finished ? .defaultAction : .cancelAction)
                }
            }
        }
        .padding(28)
        .frame(width: 600, height: 430)
        .animation(.spring(duration: 0.4), value: finished)
        .animation(.spring(duration: 0.35), value: model.integrationOn)
        .animation(.spring(duration: 0.35), value: loggedIn)
    }

    private func state(_ s: Step) -> StepState {
        if done(s) { return .done }
        return current == s ? .active : .waiting
    }
}

enum StepState { case waiting, active, done }

struct StepRow<Action: View>: View {
    let n: Int
    let title: String
    let detail: String
    let state: StepState
    let error: String?
    @ViewBuilder let action: Action

    init(n: Int, title: String, detail: String, state: StepState, error: String?, @ViewBuilder action: () -> Action) {
        self.n = n; self.title = title; self.detail = detail; self.state = state; self.error = error; self.action = action()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(state == .done ? Color.green : (state == .active ? Theme.accent : Color.primary.opacity(0.1)))
                if state == .done {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .transition(.scale)
                } else {
                    Text("\(n)").font(Theme.sans(11, .semibold))
                        .foregroundStyle(state == .active ? Color.white : Color.secondary)
                }
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(Theme.sans(14, state == .active ? .semibold : .regular))
                    .foregroundStyle(state == .waiting ? Color.secondary : Color.primary)
                if state == .active {
                    Text(detail).font(Theme.sans(12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let error { Text(error).font(Theme.sans(12)).foregroundStyle(.red) }
                    action.padding(.top, 2)
                }
            }
            .padding(.top, 2)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(state == .active ? Color.primary.opacity(0.05) : .clear))
    }
}

/// The real pill, shown at the end so people know what to look for in the menu bar.
private struct PillPreview: View {
    @ObservedObject var model: AppModel
    var body: some View {
        PillView(model: model)
            .frame(width: NSHostingView(rootView: PillContent(model: model, mode: .compact)).fittingSize.width + 2, height: 28)
    }
}
