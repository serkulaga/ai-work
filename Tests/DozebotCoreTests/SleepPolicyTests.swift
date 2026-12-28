import DozebotCore
import XCTest

final class SleepPolicyTests: XCTestCase {
    private func policy(working: Bool = true, override: SleepOverride = .auto, canControlLid: Bool = true, rules: SleepRules = SleepRules()) -> SleepPolicy {
        SleepPolicy(rules: rules, override: override, batteryFloor: 20, canControlLid: canControlLid, working: working)
    }

    private func power(battery: Bool = false, percent: Int = 80, closed: Bool = false) -> PowerState {
        PowerState(onBattery: battery, batteryPercent: percent, lidClosed: closed)
    }

    func testDefaultRulesWhileClaudeWorks() {
        XCTAssertEqual(policy().hold(in: power()), .awake)
        XCTAssertEqual(policy().hold(in: power(closed: true)), .awake)
        XCTAssertEqual(policy().hold(in: power(battery: true)), .awake)
        XCTAssertEqual(policy().hold(in: power(battery: true, closed: true)), .macOSDecides)
    }

    func testSleepsWithoutActiveWork() {
        XCTAssertEqual(policy(working: false).hold(in: power()), .sleepsSoon)
        XCTAssertEqual(policy(working: false).hold(in: power(battery: true)), .sleepsSoon)
    }

    func testAlwaysAwakeNeedsNoWork() {
        var rules = SleepRules()
        rules[onBattery: false, lidClosed: false] = .always
        XCTAssertEqual(policy(working: false, rules: rules).hold(in: power()), .awake)
    }

    func testBatteryFloor() {
        XCTAssertEqual(policy().hold(in: power(battery: true, percent: 20)), .awake)
        XCTAssertEqual(policy().hold(in: power(battery: true, percent: 19)), .sleepsSoon)
        XCTAssertEqual(policy().hold(in: power(battery: false, percent: 5)), .awake, "charging")
        XCTAssertEqual(policy(override: .awake).hold(in: power(battery: true, percent: 5)), .awake, "chosen by hand")
    }

    func testOverrides() {
        XCTAssertEqual(policy(working: false, override: .awake).hold(in: power(battery: true, closed: true)), .awake)
        XCTAssertEqual(policy(override: .normal).hold(in: power()), .macOSDecides)
    }

    func testLidNeedsPermission() {
        let without = policy(override: .awake, canControlLid: false)
        XCTAssertEqual(without.hold(in: power(closed: true)), .macOSDecides)
        XCTAssertEqual(without.settings(in: power(), sleepIsDisabled: false), .init(preventIdleSleep: true, disableSleep: false))
    }

    func testDisablesSleepBeforeTheLidCloses() {
        XCTAssertEqual(policy().settings(in: power(), sleepIsDisabled: false), .init(preventIdleSleep: true, disableSleep: true))
        XCTAssertEqual(policy().settings(in: power(battery: true), sleepIsDisabled: true), .init(preventIdleSleep: true, disableSleep: false))
        XCTAssertEqual(policy(working: false).settings(in: power(), sleepIsDisabled: true), .init(preventIdleSleep: false, disableSleep: false))
    }

    func testKeepsTheClosedMacUpThroughTheDelay() {
        let done = policy(working: false)
        XCTAssertEqual(done.settings(in: power(closed: true), sleepIsDisabled: true), .init(preventIdleSleep: true, disableSleep: true))
        XCTAssertEqual(done.settings(in: power(closed: true), sleepIsDisabled: false), .init(preventIdleSleep: false, disableSleep: false))
    }

    func testUnpluggingWithTheLidClosedLetsItSleep() {
        XCTAssertEqual(policy().settings(in: power(battery: true, closed: true), sleepIsDisabled: true), .init(preventIdleSleep: false, disableSleep: false))
    }

    func testCountdownStartsFromTheLastThingThatHappened() {
        XCTAssertEqual(SleepCountdown.remaining(delay: 300, sinceHoldEnded: 1000, sinceUserInput: 100, sinceWake: 5000), 200)
        XCTAssertEqual(SleepCountdown.remaining(delay: 300, sinceHoldEnded: 40, sinceUserInput: 9000, sinceWake: 5000), 260)
        XCTAssertEqual(SleepCountdown.remaining(delay: 300, sinceHoldEnded: 1000, sinceUserInput: 9000, sinceWake: 10), 290)
        XCTAssertEqual(SleepCountdown.remaining(delay: 300, sinceHoldEnded: 1000, sinceUserInput: 1000, sinceWake: 1000), 0)
    }
}
