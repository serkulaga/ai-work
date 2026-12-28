#if DEBUG
import DozebotCore
import SwiftUI

/// `Dozebot --pictures <folder>` saves pictures of the windows with sample data, to check them without clicking around.
@MainActor
enum Pictures {
    static var requestedFolder: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--pictures"), index + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[index + 1])
    }

    static func save(to folder: URL) {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for dark in [false, true] {
            for (name, view) in views() { save(view, dark: dark, to: folder.appendingPathComponent("\(name)\(dark ? "-dark" : "").png")) }
        }
    }

    private static func views() -> [(String, AnyView)] {
        let now = Date()
        func session(_ id: String, _ name: String, _ project: String, _ app: String, _ activity: ClaudeSession.Activity, minutes: Double) -> AppModel.Row {
            let json = #"{"pid":1,"sessionId":"\#(id)","cwd":"/work/\#(project)","name":"\#(name)","entrypoint":"\#(app)","version":"2.1.358"}"#
            return .init(session: ClaudeSession(json: Data(json.utf8))!, activity: activity, since: now.addingTimeInterval(-minutes * 60))
        }
        func model(_ first: ClaudeSession.Activity, _ second: ClaudeSession.Activity, summary: SessionSummary, power: PowerState = .init(onBattery: false, batteryPercent: 80, lidClosed: false),
                   usage percent: Int = 34, report: LidReport? = nil, paused: Bool = false, allowed: Bool = true) -> AppModel {
            let model = AppModel(defaults: MemoryDefaults())
            let reset = now.addingTimeInterval(7200)
            let task = PausedTask(name: "", cwd: "", folder: "", resetsAt: reset, isChosen: true)
            let policy = SleepPolicy(rules: SleepRules(), override: .auto, batteryFloor: 20, canControlLid: allowed, working: summary.working > 0)
            model.show(text: PanelText(policy: policy, power: power, sessions: summary, delay: 300, clock: AppModel.clock),
                       rows: [session("a", "Add sleep rules", "dozebot", "claude-vscode", first, minutes: 22), session("b", "Refactor login form", "web-app", "cli", second, minutes: 3),
                              session("c", "Weekly notes with a very long name that does not fit", "notes", "claude-desktop", .idle, minutes: 130)],
                       usage: PlanUsage(fetchedAt: now, fiveHour: .init(percent: percent, resetsAt: reset), week: .init(percent: 62, resetsAt: now.addingTimeInterval(260_000))),
                       report: report, paused: paused ? ["a": task, "b": task] : [:], allowed: allowed)
            return model
        }
        let reset = now.addingTimeInterval(7200)
        var report = LidReport(closedAt: now.addingTimeInterval(-30000), working: 2)
        report.workStopped(at: now.addingTimeInterval(-22560), .finished)
        report.slept(at: now.addingTimeInterval(-22260))
        report.opened(at: now)
        var asked = LidReport(closedAt: now.addingTimeInterval(-3000), working: 1)
        asked.workStopped(at: now.addingTimeInterval(-1800), .needsYou)
        asked.opened(at: now)
        let working = model(.working, .working, summary: .init(working: 2))
        // The paused session is the ninth.
        let many = model(.working, .working, summary: .init(working: 8))
        let paused = PausedTask(name: "Paused task", cwd: "", folder: "", resetsAt: reset, isChosen: false)
        many.show(text: many.text, rows: (1...8).map { session("s\($0)", "Task \($0)", "web-app", "cli", .working, minutes: Double($0)) }
                    + [session("p", "Paused task", "web-app", "cli", .paused(until: reset), minutes: 50), session("i", "Old task", "web-app", "cli", .idle, minutes: 90)],
                  usage: many.usage, paused: ["p": paused])
        return [
            ("panel-working", AnyView(PanelView(model: working))),
            ("panel-idle", AnyView(PanelView(model: model(.idle, .idle, summary: .init())))),
            ("panel-waiting", AnyView(PanelView(model: model(.waiting, .idle, summary: .init(waiting: 1), power: .init(onBattery: true, batteryPercent: 71, lidClosed: false))))),
            ("panel-stuck", AnyView(PanelView(model: model(.stuck, .idle, summary: .init(stuckFor: 1320))))),
            ("panel-battery", AnyView(PanelView(model: model(.working, .idle, summary: .init(working: 1), power: .init(onBattery: true, batteryPercent: 18, lidClosed: false))))),
            ("panel-near-limit", AnyView(PanelView(model: model(.working, .working, summary: .init(working: 2), usage: 91)))),
            ("panel-limit", AnyView(PanelView(model: model(.paused(until: reset), .paused(until: reset), summary: .init(pausedUntil: reset), usage: 100, paused: true)))),
            ("panel-lid-report", AnyView(PanelView(model: model(.idle, .idle, summary: .init(), report: report)))),
            ("panel-lid-report-needs-you", AnyView(PanelView(model: model(.waiting, .idle, summary: .init(waiting: 1), report: asked)))),
            ("panel-many", AnyView(PanelView(model: many))),
            ("settings-sleep", AnyView(SleepSettings(model: working))),
            ("settings-sleep-not-allowed", AnyView(SleepSettings(model: model(.idle, .idle, summary: .init(), allowed: false)))),
            ("settings-claude", AnyView(ClaudeSettings(model: working))),
            ("settings-general", AnyView(GeneralSettings(model: working))),
            ("settings-general-not-allowed", AnyView(GeneralSettings(model: model(.idle, .idle, summary: .init(), allowed: false)))),
            ("setup", AnyView(SetupView(model: working))),
            ("icons", AnyView(HStack(spacing: 14) { ForEach(RobotState.allCases, id: \.self) { state in
                Image(nsImage: RobotIcon.image(state, size: 18))
                Image(nsImage: RobotIcon.image(state, size: 64))
            } }.padding(14))),
        ]
    }

    private static func save(_ view: AnyView, dark: Bool, to file: URL) {
        let hosting = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        guard let picture = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: picture)
        try? picture.representation(using: .png, properties: [:])?.write(to: file)
    }
}
#endif
