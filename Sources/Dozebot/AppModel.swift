import DozebotCore
import AppKit

/// A session that a plan limit stopped and that may continue after the reset.
struct PausedTask: Codable, Equatable {
    var name: String
    var cwd: String
    var folder: String
    var resetsAt: Date
    /// The user ticked it. Doesn't count while the setting is to continue all.
    var isChosen: Bool
}

/// A time that `pmset` wakes the Mac at. It is kept in macOS, so it outlives the app.
private struct ScheduledWake: Codable {
    var reset: Date
    var date: Date
}

/// Looks at the Mac and at Claude every few seconds, acts on it, and holds what the windows show.
@MainActor
final class AppModel: ObservableObject {
    struct Row: Identifiable, Equatable {
        var session: ClaudeSession
        var activity: ClaudeSession.Activity
        /// Since when it is in this state.
        var since: Date
        var id: String { session.id }
    }

    @Published var settings: AppSettings { didSet { if settings != oldValue { save(); update() } } }
    @Published var override: SleepOverride { didSet { if override != oldValue { save(); update() } } }
    @Published private(set) var text: PanelText
    @Published private(set) var rows: [Row] = []
    @Published private(set) var usage: PlanUsage?
    @Published private(set) var report: LidReport?
    @Published private(set) var paused: [String: PausedTask] { didSet { if paused != oldValue { save() } } }
    @Published private(set) var lidAllowed = false
    @Published private(set) var wakeAllowed = false
    /// `disablesleep` is on, but not by this app.
    @Published private(set) var sleepIsOffElsewhere = false

    /// macOS doesn't let the app show notifications.
    @Published private(set) var notificationsAreOff = false

    private static let interval: TimeInterval = TestMode.isOn ? 0.3 : 5
    /// Claude Code's own clock and the server's can differ a little.
    private static let resumeMargin: TimeInterval = TestMode.isOn ? 1 : 60
    private static let sleepWarning = "Sleeping in 1 minute"

    private let control: SleepControl
    private let reader: ClaudeReader
    private let notifier = Notifier()
    private let defaults: UserDefaults
    private var engine = SleepEngine()
    private var events = EventDetector()
    private var usageRefresh = UsageRefresh()
    private var isRefreshingUsage = false
    private var snapshot = ClaudeSnapshot()
    private var keptWaiting: [String: Date] = [:]
    private var closedReport: LidReport?
    /// Sessions that worked at some time since the lid closed.
    private var workedWithLidClosed: Set<String> = []
    private var lidWasClosed = false
    private var scheduledWake: ScheduledWake? { didSet { defaults.set(try? JSONEncoder().encode(scheduledWake), forKey: "wake") } }
    /// Continued sessions need a moment before they show up as working.
    private var resumingUntil = Date.distantPast
    private var isReading = false
    private var hasRead = false
    private var timer: Timer?

    init(defaults: UserDefaults = .standard, reader: ClaudeReader = ClaudeReader()) {
        self.defaults = defaults
        self.reader = reader
        control = SleepControl(defaults: defaults)
        func load<T: Decodable>(_ key: String) -> T? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        let settings: AppSettings = load("settings") ?? AppSettings()
        let override = SleepOverride(rawValue: defaults.string(forKey: "override") ?? "") ?? .auto
        self.settings = settings
        self.override = override
        paused = load("paused") ?? [:]
        scheduledWake = load("wake")
        text = PanelText(policy: SleepPolicy(rules: settings.rules, override: override, batteryFloor: settings.batteryFloor, canControlLid: false, working: false),
                         power: PowerState(onBattery: false, batteryPercent: nil, lidClosed: false), sessions: SessionSummary(), delay: 300, clock: Self.clock)
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(settings), forKey: "settings")
        defaults.set(override.rawValue, forKey: "override")
        defaults.set(try? JSONEncoder().encode(paused), forKey: "paused")
    }

    func start() {
        notifier.onButton = { [weak self] button, sessionID in self?.pressed(button, sessionID: sessionID) }
        notifier.start()

        // The user may come back from System Settings, where this can change.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkNotifications() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSleep() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.engine.woke(at: Date())
                self?.read()
            }
        }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        read()
    }

    func stop() {
        timer?.invalidate()
        cancelWake()  // nobody would continue the tasks
        control.restoreNormalSleep()
    }

    func read() {
        guard !isReading else { return }
        isReading = true
        Task {
            snapshot = await reader.snapshot()
            isReading = false
            hasRead = true
            update()
        }
    }

    func panelOpened() {
        read()
        if settings.showUsage { refreshUsage(.panelOpened) }
    }

    private func refreshUsage(_ reason: UsageRefresh.Reason) {
        guard hasRead, !isRefreshingUsage, usageRefresh.begin(reason, fetchedAt: snapshot.usage?.fetchedAt, now: Date()) else { return }
        isRefreshingUsage = true
        Task {
            let result = await Task.detached { UsageRefresher.refresh() }.value
            isRefreshingUsage = false
            if !result.ok { NSLog("Dozebot: could not refresh the plan usage: %@", result.message) }
            read()
        }
    }

    // MARK: Every few seconds

    private func policy(working: Bool) -> SleepPolicy {
        SleepPolicy(rules: settings.rules, override: override, batteryFloor: settings.batteryFloor, canControlLid: control.canControlLid, working: working)
    }

    private func update() {
        guard hasRead else { return }
        let now = Date()
        let power = PowerMonitor.read()
        updateRows(now: now)
        updatePaused(now: now, power: power)

        let working = rows.filter { $0.activity == .working }.count
        let waiting = rows.filter { $0.activity == .waiting }.count
        let isWorking = working > 0 || (settings.waitingCountsAsWork && waiting > 0) || now < resumingUntil
        let policy = policy(working: isWorking)
        let delay = TimeInterval(settings.sleepDelayMinutes * 60)
        let isSleepOffElsewhere = control.isSleepOffElsewhere
        var heldBy = PowerMonitor.appsKeepingAwake(except: Set(snapshot.sessions.map(\.session.pid)))
        if isSleepOffElsewhere { heldBy.insert("a macOS setting", at: 0) }

        let output = engine.step(.init(now: now, power: power, policy: policy, sleepIsDisabled: PowerMonitor.isSleepDisabled(),
                                       sinceUserInput: PowerMonitor.secondsSinceUserInput(), heldByOthers: !heldBy.isEmpty,
                                       sleepIsOffElsewhere: isSleepOffElsewhere, delay: delay))
        control.apply(output.settings)
        updateReport(now: now, power: power)
        if output.withdrawWarning { notifier.removeSleepWarning(title: Self.sleepWarning) }
        if output.warn && settings.warnBeforeSleep { notifier.post(.sleep, title: Self.sleepWarning, body: "Claude has no active work.") }

        let summary = SessionSummary(working: working, waiting: waiting, stuckFor: rows.filter { $0.activity == .stuck }.map { now.timeIntervalSince($0.since) }.max(),
                                     pausedUntil: rows.compactMap { if case .paused(let until) = $0.activity { return until } else { return nil } }.min())
        text = PanelText(policy: policy, power: power, sessions: summary, delay: delay, heldBy: heldBy, clock: Self.clock)
        usage = snapshot.usage
        lidAllowed = control.canControlLid
        wakeAllowed = control.canWake
        sleepIsOffElsewhere = isSleepOffElsewhere
        notify(now: now)
        if working > 0 && settings.usageWarning > 0 { refreshUsage(.working) }

        if output.sleep { sleepNow() }
    }

    private func updateRows(now: Date) {
        let stuckAfter = TimeInterval(settings.stuckMinutes * 60)
        rows = snapshot.sessions.map { info in
            let progress = [info.lastProgress, keptWaiting[info.session.id]].compactMap { $0 }.max()
            let activity = info.session.activity(now: now, lastProgress: progress, stuckAfter: stuckAfter, limitReset: info.limitReset)
            let since = activity == .stuck ? max(info.session.statusSince, info.lastProgress ?? .distantPast) : info.session.statusSince
            return Row(session: info.session, activity: activity, since: since)
        }.sorted { ($0.activity.order, $1.since, $0.id) < ($1.activity.order, $0.since, $1.id) }
        keptWaiting = keptWaiting.filter { kept in rows.contains { $0.id == kept.key && $0.session.status == .working } }
    }

    private func updateReport(now: Date, power: PowerState) {
        let working = Set(rows.filter { $0.activity == .working }.map(\.id))
        if power.lidClosed && !lidWasClosed {
            workedWithLidClosed = working
            closedReport = working.isEmpty ? nil : LidReport(closedAt: now, working: working.count)
        } else if power.lidClosed {
            workedWithLidClosed.formUnion(working)
            if working.isEmpty {
                closedReport?.workStopped(at: now, LidReport.Stop(rows.filter { workedWithLidClosed.contains($0.id) }.map(\.activity)))
            } else {
                closedReport?.workStarted(at: now)
            }
        } else if lidWasClosed, var finished = closedReport {
            finished.opened(at: now)
            report = finished
            closedReport = nil
        }
        lidWasClosed = power.lidClosed
    }

    private func notify(now: Date) {
        var found = events.update(sessions: rows.map { ($0.session, $0.activity) }, stuckAfter: TimeInterval(settings.stuckMinutes * 60))
        found += events.update(usage: snapshot.usage, threshold: settings.usageWarning > 0 ? settings.usageWarning : nil, now: now)
        for event in found {
            switch event {
            case .finished(let id, let name, let worked) where settings.notifyFinished:
                notifier.post(.session, title: "Claude finished", body: "\(name), \(Durations.text(worked)) of work", sessionID: id)
            case .needsYou(let id, let name) where settings.notifyNeedsYou:
                notifier.post(.session, title: "Claude needs you", body: "\(name) is waiting for an answer", sessionID: id)
            case .stuck(let id, let name, let after) where settings.notifyStuck:
                notifier.post(.stuck, title: "A session looks stuck", body: "\(name), no progress for \(Durations.text(after))", sessionID: id)
            case .usage(let window, let percent, let reset):
                notifier.post(.info, title: "Plan usage is at \(percent)%", body: window + (reset.map { ", resets at \(Self.clock($0))" } ?? ""), about: window)
            default: break
            }
        }
    }

    // MARK: Plan limits

    private func updatePaused(now: Date, power: PowerState) {
        defer {
            // The user unticked the task or went on with it by hand: don't wake the Mac for nothing.
            if let wake = scheduledWake, !paused.values.contains(where: { $0.resetsAt == wake.reset && continues($0) }) { cancelWake() }
        }
        guard settings.afterLimit != .nothing else {
            paused = [:]
            return
        }
        var tasks = paused
        for info in snapshot.sessions {
            let id = info.session.id
            // Someone went on with it by hand, or it hit another limit.
            if let task = tasks[id], task.resetsAt != info.limitReset { tasks[id] = nil }
            if tasks[id] == nil, let reset = info.limitReset, reset > now {
                tasks[id] = PausedTask(name: info.session.name, cwd: info.session.cwd, folder: info.session.projectFolder, resetsAt: reset, isChosen: false)
            }
        }
        let due = tasks.filter { $0.value.resetsAt.addingTimeInterval(Self.resumeMargin) <= now }
        // With the lid closed, only where the rules let Claude work.
        let mayWork = !power.lidClosed || policy(working: true).hold(in: power) == .awake
        for (id, task) in due where !continues(task) || mayWork || now.timeIntervalSince(task.resetsAt) > 86400 { tasks[id] = nil }
        paused = tasks
        let ready = due.filter { continues($0.value) && mayWork && now.timeIntervalSince($0.value.resetsAt) <= 86400 }
        if !ready.isEmpty { resume(ready) }
    }

    private func resume(_ tasks: [String: PausedTask]) {
        resumingUntil = Date().addingTimeInterval(90)
        Task {
            var continued = 0
            for (id, task) in tasks {
                guard await reader.limitReset(id: id, folder: task.folder) == task.resetsAt else { continue }
                let result = await Task.detached { TaskResumer.resume(sessionID: id, cwd: task.cwd) }.value
                if result.ok {
                    continued += 1
                } else {
                    NSLog("Dozebot: could not continue %@: %@", id, result.message)
                    notifier.post(.info, title: "Couldn't continue \(task.name)", body: result.message)
                }
            }
            if continued > 0 {
                notifier.post(.info, title: "Claude is working again", body: "The limit reset and \(continued) \(continued == 1 ? "task" : "tasks") continued in the background")
            }
            read()
        }
    }

    /// Tasks that go on after the reset although their window is closed. They have no row.
    var closedTasks: [(id: String, task: PausedTask)] {
        paused.filter { task in continues(task.value) && !rows.contains { $0.id == task.key } }.map { ($0.key, $0.value) }.sorted { $0.id < $1.id }
    }

    func continues(_ task: PausedTask) -> Bool { settings.afterLimit == .all || task.isChosen }

    func choose(_ id: String, _ isChosen: Bool) { paused[id]?.isChosen = isChosen }

    private func willSleep() {
        let power = PowerMonitor.read()
        let now = Date()
        if power.lidClosed && !lidWasClosed { updateReport(now: now, power: power) }
        closedReport?.slept(at: now)
        guard !power.lidClosed || policy(working: true).hold(in: power) == .awake,
              // A moment later than the check, or the Mac could go back to sleep before it.
              let next = WakePlan.next(resets: paused.values.filter(continues).map(\.resetsAt), margin: Self.resumeMargin + 2, now: now) else {
            cancelWake()
            return
        }
        if let wake = scheduledWake, wake.reset == next.reset, wake.date > now { return }
        cancelWake()
        if control.scheduleWake(at: next.wake) { scheduledWake = ScheduledWake(reset: next.reset, date: next.wake) }
    }

    private func cancelWake() {
        guard let wake = scheduledWake else { return }
        scheduledWake = nil
        if wake.date > Date() { control.cancelWake(at: wake.date) }
    }

    // MARK: Buttons

    func open(_ session: ClaudeSession) { SessionOpener.open(session) }

    func keepWaiting(_ id: String) {
        keptWaiting[id] = Date()
        update()
    }

    func sleepNow() {
        notifier.removeSleepWarning(title: Self.sleepWarning)
        control.sleepNow()
    }

    func dismissReport() { report = nil }

    func checkNotifications() {
        Task { if let off = await notifier.areOff() { notificationsAreOff = off } }
    }

    func turnOnNotifications() {
        Task {
            await notifier.turnOn()
            checkNotifications()
        }
    }

    func allow(_ permission: AdminPermission) { change { try control.allow(permission) } }

    func remove(_ permission: AdminPermission) {
        if permission == .wake { cancelWake() }
        change { try control.remove(permission) }
    }

    func restoreSleep() { change { try control.turnSleepOn() } }

    private func change(_ action: () throws -> Void) {
        do {
            try action()
        } catch SleepControl.Failure.cancelled {
            // Nothing changed.
        } catch {
            Alerts.show("Couldn't change the permission", error)
        }
        update()
    }

    private func pressed(_ button: Notifier.Button, sessionID: String?) {
        switch button {
        case .open: if let row = rows.first(where: { $0.id == sessionID }) { open(row.session) }
        case .keepWaiting: if let sessionID { keepWaiting(sessionID) }
        case .sleepNow: sleepNow()
        case .stayAwake: override = .awake
        }
    }

    /// "18:40" today, "Tue 19:00" on another day.
    static func clock(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? time : "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    #if DEBUG
    /// Fills in fixed values for pictures of the windows.
    func show(text: PanelText, rows: [Row], usage: PlanUsage?, report: LidReport? = nil, paused: [String: PausedTask] = [:], allowed: Bool = true) {
        notificationsAreOff = !allowed
        self.text = text
        self.rows = rows
        self.usage = usage
        self.report = report
        self.paused = paused
        lidAllowed = allowed
    }
    #endif
}

private extension ClaudeSession.Activity {
    /// What needs attention comes first.
    var order: Int {
        switch self {
        case .waiting: return 0
        case .stuck: return 1
        case .working: return 2
        case .paused: return 3
        case .idle: return 4
        }
    }
}

/// The app has no Dock icon, so it has to come forward or an alert opens behind other windows.
@MainActor
enum Alerts {
    static func comeForward() {
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    static func show(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        comeForward()
        alert.runModal()
    }
}
