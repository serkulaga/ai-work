import DozebotCore
import XCTest

final class SleepEngineTests: XCTestCase {
    private var engine = SleepEngine()
    private var working = true
    private var power = PowerState(onBattery: false, batteryPercent: 80, lidClosed: false)
    private var override = SleepOverride.auto
    private var disabled = false
    private var held = false
    private var offElsewhere = false
    private var idle: TimeInterval = 100_000

    override func setUp() {
        engine = SleepEngine()
        working = true
        power = PowerState(onBattery: false, batteryPercent: 80, lidClosed: false)
        override = .auto
        disabled = false
        held = false
        offElsewhere = false
        idle = 100_000
    }

    @discardableResult
    private func step(_ time: TimeInterval) -> SleepEngine.Output {
        let policy = SleepPolicy(rules: SleepRules(), override: override, batteryFloor: 20, canControlLid: true, working: working)
        let output = engine.step(.init(now: Date(timeIntervalSince1970: time), power: power, policy: policy, sleepIsDisabled: disabled,
                                       sinceUserInput: idle, heldByOthers: held, sleepIsOffElsewhere: offElsewhere, delay: 300))
        disabled = output.settings.disableSleep
        return output
    }

    /// Steps every 5 seconds. Returns when the engine warned and when it asked for sleep.
    private func run(from start: Int, to end: Int) -> (warned: [Int], slept: [Int]) {
        var result: (warned: [Int], slept: [Int]) = ([], [])
        for time in stride(from: start, through: end, by: 5) {
            let output = step(TimeInterval(time))
            if output.warn { result.warned.append(time) }
            if output.sleep { result.slept.append(time) }
        }
        return result
    }

    func testNeverSleepsWhileClaudeWorks() {
        XCTAssertEqual(run(from: 0, to: 4000).slept, [])
        XCTAssertTrue(disabled)
    }

    func testWarnsAndSleepsAfterTheWorkEnds() {
        _ = run(from: 0, to: 1000)
        working = false
        let result = run(from: 1005, to: 1310)
        XCTAssertEqual(result.warned, [1245])
        XCTAssertEqual(result.slept, [1305])
    }

    func testWithdrawsTheWarningWhenWorkStartsAgain() {
        working = false
        XCTAssertEqual(run(from: 0, to: 270).warned, [240])
        XCTAssertFalse(step(275).withdrawWarning)
        working = true
        XCTAssertTrue(step(280).withdrawWarning)
        XCTAssertFalse(step(285).withdrawWarning, "only once")
    }

    func testWithdrawsTheWarningWhenSomeoneComesBack() {
        working = false
        _ = run(from: 0, to: 270)
        idle = 2
        XCTAssertTrue(step(275).withdrawWarning)
    }

    func testNeverSleepsWhenTheUserTurnedSleepOff() {
        working = false
        disabled = true
        offElsewhere = true
        XCTAssertEqual(run(from: 0, to: 2000).slept, [])
        power = PowerState(onBattery: true, batteryPercent: 80, lidClosed: true)
        XCTAssertEqual(run(from: 2005, to: 4000).slept, [])
    }

    func testAsksForSleepOnlyOnceAMinute() {
        working = false
        XCTAssertEqual(run(from: 0, to: 370).slept, [300, 360])
    }

    func testWorkThatStartsAgainStopsTheCountdown() {
        working = false
        _ = run(from: 0, to: 200)
        working = true
        step(205)
        working = false
        XCTAssertEqual(run(from: 210, to: 505).slept, [])
        XCTAssertEqual(run(from: 510, to: 515).slept, [510])
    }

    func testSomeoneAtTheMacKeepsItAwake() {
        working = false
        idle = 3
        let result = run(from: 0, to: 2000)
        XCTAssertEqual(result.slept, [])
        XCTAssertEqual(result.warned, [])
    }

    func testAVideoKeepsItAwakeAndTheCountdownStartsAfterIt() {
        working = false
        held = true
        XCTAssertEqual(run(from: 0, to: 2000).slept, [])
        held = false
        XCTAssertEqual(run(from: 2005, to: 2295).slept, [])
        XCTAssertEqual(run(from: 2300, to: 2300).slept, [2300])
    }

    func testDoesNotSleepRightAfterWaking() {
        working = false
        _ = run(from: 0, to: 300)
        // Eight hours later someone opens the lid, but touches nothing yet.
        XCTAssertEqual(run(from: 29000, to: 29295).slept, [])
        XCTAssertEqual(run(from: 29300, to: 29300).slept, [29300])
    }

    func testClosedLidStaysUpThroughTheDelay() {
        step(0)
        power.lidClosed = true
        _ = run(from: 5, to: 600)
        working = false
        XCTAssertEqual(run(from: 605, to: 900).slept, [])
        XCTAssertTrue(disabled)
        XCTAssertEqual(run(from: 905, to: 905).slept, [905])
    }

    func testUnpluggingWithTheLidClosedSleepsSoon() {
        step(0)
        power.lidClosed = true
        step(5)
        XCTAssertTrue(disabled)
        power.onBattery = true
        XCTAssertEqual(run(from: 10, to: 60).slept, [20])
        XCTAssertFalse(disabled)
    }

    func testLowBatteryEndsTheWork() {
        power.onBattery = true
        power.batteryPercent = 19
        XCTAssertEqual(run(from: 0, to: 300).slept, [300])
    }

    func testNormalSleepLeavesEverythingToMacOS() {
        override = .normal
        let output = step(0)
        XCTAssertEqual(output.settings, .init(preventIdleSleep: false, disableSleep: false))
        XCTAssertEqual(run(from: 5, to: 4000).slept, [])
    }

    func testSettingsSurviveOtherVersions() throws {
        var settings = AppSettings()
        settings.rules.batteryClosed = .always
        settings.usageWarning = 80
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)), settings)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"batteryFloor":30,"afterLimit":"new value","sleepDelayMinutes":"x"}"#.utf8))
        XCTAssertEqual(old.batteryFloor, 30)
        XCTAssertEqual(old.afterLimit, .chosen)
        XCTAssertEqual(old.sleepDelayMinutes, 5)
    }
}
