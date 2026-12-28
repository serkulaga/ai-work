import DozebotCore
import ServiceManagement
import SwiftUI

struct SleepSettings: View {
    @ObservedObject var model: AppModel

    private static let states: [(title: String, onBattery: Bool, lidClosed: Bool)] = [
        ("On charger, lid open", false, false), ("On charger, lid closed", false, true),
        ("On battery, lid open", true, false), ("On battery, lid closed", true, true),
    ]
    private static let choices: [(rule: SleepRule, title: String)] = [
        (.normal, "Normal sleep"), (.whileWorking, "Awake while Claude works"), (.always, "Always awake"),
    ]

    var body: some View {
        Form {
            Section {
                Grid(horizontalSpacing: 8, verticalSpacing: 10) {
                    GridRow {
                        Text("When the Mac is").gridColumnAlignment(.leading)
                        ForEach(Self.choices, id: \.rule) { Text($0.title).multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(width: 96) }
                    }
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    ForEach(Self.states, id: \.title) { state in
                        Divider()
                        GridRow {
                            Text(state.title).frame(maxWidth: .infinity, alignment: .leading)
                            ForEach(Self.choices, id: \.rule) { choice in
                                RuleButton(title: "\(state.title): \(choice.title)", isOn: model.settings.rules[onBattery: state.onBattery, lidClosed: state.lidClosed] == choice.rule) {
                                    model.settings.rules[onBattery: state.onBattery, lidClosed: state.lidClosed] = choice.rule
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("Keep the Mac awake")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    note("With the lid closed the Mac gets hot. Don't put it in a bag while Claude works.")
                    if !model.lidAllowed {
                        HStack {
                            Text("The lid-closed rules need your admin password once.").font(.system(size: 12)).foregroundStyle(Color.warning)
                            Spacer()
                            Button("Allow…") { model.allow(.lid) }
                        }
                    }
                }
            }
            Section("Let it sleep") {
                Picker(selection: $model.settings.sleepDelayMinutes) {
                    ForEach([1, 5, 15, 30], id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                } label: { title("When Claude stops, sleep after", "Only if nobody is using the Mac") }
                Picker(selection: $model.settings.batteryFloor) {
                    ForEach([10, 20, 30, 50], id: \.self) { Text("\($0)%").tag($0) }
                } label: { title("On battery, allow sleep below", "Even if Claude is working") }
            }
        }
        .settingsForm()
    }
}

private struct RuleButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "largecircle.fill.circle" : "circle")
                .font(.system(size: 15))
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                .frame(width: 96, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct ClaudeSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("What counts as active work") {
                LabeledContent("Claude is answering or running a tool", value: "Always")
                Toggle(isOn: $model.settings.waitingCountsAsWork) { title("Claude is waiting for your answer", "Off: the Mac can sleep until you answer") }
                Picker(selection: $model.settings.stuckMinutes) {
                    ForEach([10, 20, 30, 60], id: \.self) { Text($0 == 60 ? "1 hour" : "\($0) minutes").tag($0) }
                } label: { title("A session is stuck after", "Without progress for this long, the Mac can sleep") }
            }
            Section("After a plan limit resets") {
                Picker(selection: $model.settings.afterLimit) {
                    Text("Do nothing").tag(AfterLimit.nothing)
                    Text("Continue those I choose").tag(AfterLimit.chosen)
                    Text("Continue all").tag(AfterLimit.all)
                } label: { title("Claude's paused tasks", "They continue in the background, even if you're away") }
                LabeledContent {
                    if model.wakeAllowed { Button("Remove") { model.remove(.wake) } } else { Button("Allow…") { model.allow(.wake) } }
                } label: { title("Wake the Mac to continue", model.wakeAllowed ? "Allowed" : "Needs your admin password once") }
            }
            Section("Show in the panel") {
                Toggle("Sessions", isOn: $model.settings.showSessions)
                Toggle("Plan usage", isOn: $model.settings.showUsage)
            }
            Section {
                LabeledContent("Claude Code", value: model.rows.compactMap(\.session.version).max { $0.compare($1, options: .numeric) == .orderedAscending } ?? "No open sessions")
                LabeledContent("Open sessions", value: "\(model.rows.count), \(model.rows.filter { $0.activity == .working }.count) working")
            } header: {
                Text("Found on this Mac")
            } footer: {
                note("Dozebot reads Claude's status files in ~/.claude and the usage saved in ~/.claude.json. It checks the end of a stopped session for a limit message. Dozebot itself sends nothing. To keep the usage current, it runs Claude Code's /usage command, which asks Anthropic and uses no tokens.")
            }
        }
        .settingsForm()
    }
}

struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("App") {
                Toggle("Start at login", isOn: Binding(get: { startsAtLogin }, set: setStartAtLogin))
            }
            Section("Notify me when") {
                if model.notificationsAreOff {
                    LabeledContent {
                        Button("Turn on…") { model.turnOnNotifications() }
                    } label: {
                        Text("Notifications are off in macOS").foregroundStyle(Color.warning)
                    }
                }
                Toggle("Claude finishes", isOn: $model.settings.notifyFinished)
                Toggle("Claude needs me", isOn: $model.settings.notifyNeedsYou)
                Toggle("A session looks stuck", isOn: $model.settings.notifyStuck)
                Picker(selection: $model.settings.usageWarning) {
                    Text("Never").tag(0)
                    Text("80%").tag(80)
                    Text("90%").tag(90)
                } label: { title("Plan usage reaches", "For the 5-hour and the weekly limit") }
                Toggle(isOn: $model.settings.warnBeforeSleep) { title("The Mac sleeps in 1 minute", "With a Stay awake button") }
            }
            Section {
                LabeledContent {
                    if model.lidAllowed { Button("Remove") { model.remove(.lid) } } else { Button("Allow…") { model.allow(.lid) } }
                } label: { title("Control sleep with the lid closed", model.lidAllowed ? "Allowed without a password" : "Needs your admin password once") }
            } header: {
                Text("Permission")
            } footer: {
                note("Without it, the lid-closed rules don't work. Quitting Dozebot turns normal sleep back on.")
            }
        }
        .settingsForm()
        .onAppear {
            model.checkNotifications()
            readStartAtLogin()
        }
        // It can change in System Settings while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in readStartAtLogin() }
    }

    private func setStartAtLogin(_ isOn: Bool) {
        let service = SMAppService.mainApp
        do {
            if isOn { try service.register() } else { try service.unregister() }
        } catch {
            Alerts.show("Couldn't change Start at login", error)
        }
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        readStartAtLogin()
    }

    private func readStartAtLogin() { startsAtLogin = SMAppService.mainApp.status == .enabled }
}

/// Shown once, before the first use.
struct SetupView: View {
    @ObservedObject var model: AppModel
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(nsImage: RobotIcon.image(.awakeLidClosed, size: 44)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Let Claude work with the lid closed").font(.system(size: 19, weight: .semibold))
                Text("macOS needs an admin password to change this. Allow it once and Dozebot can switch it by itself when Claude starts and stops.").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("It allows only these two commands:").foregroundStyle(.secondary)
                Text("pmset -a disablesleep 1\npmset -a disablesleep 0").font(.system(size: 12, design: .monospaced)).lineSpacing(4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
            Text("You can remove it in Settings. Lid-open rules work without it.").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Not now", action: close).keyboardShortcut(.cancelAction)
                Button("Allow…") {
                    model.allow(.lid)
                    if model.lidAllowed { close() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private func title(_ text: String, _ detail: String) -> some View {
    VStack(alignment: .leading, spacing: 1) {
        Text(text)
        Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
    }
}

private func note(_ text: String) -> some View {
    Text(text).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
}

private extension View {
    func settingsForm() -> some View {
        formStyle(.grouped).scrollDisabled(true).frame(width: 580).fixedSize(horizontal: false, vertical: true)
    }
}
