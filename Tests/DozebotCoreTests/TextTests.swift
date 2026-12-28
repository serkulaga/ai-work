import DozebotCore
import XCTest

final class TextTests: XCTestCase {
    private func panel(working: Int = 0, waiting: Int = 0, stuck: TimeInterval? = nil, paused: Date? = nil, override: SleepOverride = .auto,
                       battery: Bool = false, percent: Int? = 71, closed: Bool = false, canControlLid: Bool = true, heldBy: [String] = []) -> PanelText {
        PanelText(policy: SleepPolicy(rules: SleepRules(), override: override, batteryFloor: 20, canControlLid: canControlLid, working: working > 0),
                  power: PowerState(onBattery: battery, batteryPercent: percent, lidClosed: closed),
                  sessions: SessionSummary(working: working, waiting: waiting, stuckFor: stuck, pausedUntil: paused), delay: 300, heldBy: heldBy, clock: { _ in "18:40" })
    }

    func testWorking() {
        let text = panel(working: 2)
        XCTAssertEqual(text.title, "Staying awake")
        XCTAssertEqual(text.detail, "Claude is working in 2 sessions")
        XCTAssertEqual(text.robot, .awakeLidClosed)
        XCTAssertEqual(text.facts, [.init("Now", "On charger, lid open"), .init("If you close the lid", "Keeps working", .awake),
                                    .init("If you unplug", "Keeps working", .awake), .init("If you do both", "Sleeps", .sleep)])
    }

    func testRobotShowsThatTheLidMustStayOpen() {
        XCTAssertEqual(panel(working: 1, battery: true).robot, .awakeLidOpen)
        XCTAssertEqual(panel(working: 1, canControlLid: false).robot, .awakeLidOpen)
        XCTAssertEqual(panel(working: 1, canControlLid: false).facts[1].value, "Sleeps")
    }

    func testIdle() {
        let text = panel()
        XCTAssertEqual(text.title, "Ready to sleep")
        XCTAssertEqual(text.robot, .canSleep)
        XCTAssertEqual(text.facts.map(\.value), ["On charger, lid open", "Sleeps after 5 min", "Sleeps", "Stays awake"])
    }

    func testNamesTheAppThatKeepsTheMacAwake() {
        XCTAssertEqual(panel(heldBy: ["Music"]).facts[1].value, "Kept awake by Music")
        XCTAssertEqual(panel(closed: true, heldBy: ["Music"]).facts[1].value, "Sleeps after 5 min")
    }

    func testNeedsYou() {
        XCTAssertEqual(panel(working: 1, waiting: 1).title, "Claude needs you")
        XCTAssertEqual(panel(waiting: 1, battery: true).robot, .needsYou)
        XCTAssertEqual(panel(waiting: 1, battery: true).facts.first?.value, "On battery 71%, lid open")
        XCTAssertEqual(panel(stuck: 1320).detail, "No progress for 22 min")
    }

    func testLimitAndLowBattery() {
        XCTAssertEqual(panel(paused: Date()).detail, "Claude can work again at 18:40")
        XCTAssertEqual(panel(working: 1, paused: Date()).title, "Staying awake")
        let low = panel(working: 1, battery: true, percent: 18)
        XCTAssertEqual(low.title, "Sleep is allowed")
        XCTAssertEqual(low.facts.last, .init("If you plug in", "Keeps working", .awake))
    }

    func testOverridesAndDesktop() {
        XCTAssertEqual(panel(override: .awake).facts.map(\.value), ["On charger, lid open", "Stays awake", "Stays awake", "Stays awake"])
        XCTAssertEqual(panel(working: 1, override: .normal).title, "Normal sleep")
        XCTAssertEqual(panel(working: 1, percent: nil).facts.count, 2, "no battery to unplug from")
    }

    func testDurations() {
        XCTAssertEqual([0, 59, 60, 3600, 7440, 86400, 200_000].map { Durations.text($0) }, ["under 1 min", "under 1 min", "1 min", "1 h", "2 h 4 min", "1 day", "2 days"])
        XCTAssertEqual(Durations.short(7440), "2 h")
    }

    func testLidReport() {
        let start = Date(timeIntervalSince1970: 0)
        var report = LidReport(closedAt: start, working: 2)
        report.workStopped(at: start.addingTimeInterval(7440), .finished)
        report.slept(at: start.addingTimeInterval(7740))
        report.slept(at: start.addingTimeInterval(9000))
        report.opened(at: start.addingTimeInterval(30000))
        XCTAssertEqual(report.entries.map(\.text), ["Lid closed, 2 sessions working", "Claude finished", "Mac went to sleep", "You opened the lid"])
        XCTAssertEqual(report.worked, 7440)
        XCTAssertEqual(report.title, "Claude finished")
        var slept = LidReport(closedAt: start, working: 1)
        slept.slept(at: start.addingTimeInterval(5))
        slept.opened(at: start.addingTimeInterval(500))
        XCTAssertNil(slept.worked)
        XCTAssertEqual(slept.title, "Claude was still working")
    }

    func testLidReportSaysWhyClaudeStopped() {
        let start = Date(timeIntervalSince1970: 0)
        let paused = ClaudeSession.Activity.paused(until: start)
        for (activities, title) in [([], "Claude finished"), ([.idle, .idle], "Claude finished"), ([.idle, .waiting], "Claude needs you"), ([.stuck, .waiting], "Claude needs you"),
                                    ([.stuck, paused], "A session looks stuck"), ([.idle, paused], "Plan limit reached")] as [([ClaudeSession.Activity], String)] {
            var report = LidReport(closedAt: start, working: 1)
            report.workStopped(at: start.addingTimeInterval(60), LidReport.Stop(activities))
            XCTAssertEqual(report.title, title)
            report.workStarted(at: start.addingTimeInterval(70))
            XCTAssertEqual(report.title, "Claude was still working")
        }
    }

    func testAdminPermission() {
        XCTAssertEqual(AdminPermission.lid.rule(user: "sk"), "sk ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1")
        XCTAssertEqual(AdminPermission.wake.rule(user: "sk")?.hasSuffix(#"[0-9][0-9]\:[0-9][0-9]\:[0-9][0-9]"#), true)
        XCTAssertEqual(AdminPermission.wake.rule(user: "sk")?.contains("pmset schedule cancel wake [0-9]"), true)
        for bad in ["", "ALL", "a b", "a,b", "a'b", "%admin", "#0"] { XCTAssertNil(AdminPermission.lid.rule(user: bad), bad) }
        let script = AdminPermission.wake.installScript(user: "sk")!
        XCTAssertTrue(script.contains(#"\\:"#), "backslashes are escaped for AppleScript")
        XCTAssertTrue(script.contains("visudo -cqf"))
        XCTAssertTrue(script.hasSuffix("with administrator privileges"))
    }

    func testPmset() {
        XCTAssertEqual(Pmset.disableSleep(true), ["-a", "disablesleep", "1"])
        XCTAssertEqual(Pmset.scheduleWake(at: Date(timeIntervalSince1970: 1_798_296_000), timeZone: TimeZone(identifier: "UTC")!), ["schedule", "wake", "12/26/26 14:40:00"])
        XCTAssertEqual(Pmset.cancelWake(at: Date(timeIntervalSince1970: 1_798_296_000), timeZone: TimeZone(identifier: "UTC")!), ["schedule", "cancel", "wake", "12/26/26 14:40:00"])
    }

    func testWakesForTheNextResetThatIsStillAhead() {
        let now = Date(timeIntervalSince1970: 100_000)
        func next(_ resets: [TimeInterval]) -> [TimeInterval]? {
            WakePlan.next(resets: resets.map(now.addingTimeInterval), margin: 60, now: now).map { [$0.reset.timeIntervalSince(now), $0.wake.timeIntervalSince(now)] }
        }
        XCTAssertEqual(next([7200, 3600]), [3600, 3660])
        XCTAssertEqual(next([-300, 7200]), [7200, 7260], "a reset in the past doesn't hide the next one")
        XCTAssertEqual(next([-50, 7200]), [-50, 30], "seconds away: a little later instead of never")
        XCTAssertNil(next([-60]))
        XCTAssertNil(next([]))
    }
}
