@testable import DozebotCore
import XCTest

final class ClaudeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_285_000)

    private func session(status: String = "busy", id: String = "a", since: TimeInterval = 0, extra: String = "") -> ClaudeSession {
        let ms = (now.timeIntervalSince1970 + since) * 1000
        return ClaudeSession(json: Data(#"{"pid":42,"sessionId":"\#(id)","cwd":"/Users/me/work/ai-work","name":"Add rules","status":"\#(status)","statusUpdatedAt":\#(ms),"entrypoint":"claude-vscode"\#(extra)}"#.utf8))!
    }

    func testReadsSessionFile() {
        let read = session(extra: #","version":"2.1.358","kind":"interactive","procStart":"Sat Dec 26 11:27:30 2026","unknown":{"x":1}"#)
        XCTAssertEqual(read.status, .working)
        XCTAssertEqual(read.project, "ai-work")
        XCTAssertEqual(read.app, "VS Code")
        XCTAssertEqual(read.statusSince, now)
        XCTAssertEqual(read.processStart, ISO8601DateFormatter().date(from: "2026-12-26T11:27:30Z"))
        XCTAssertEqual(session(extra: #","kind":"bg""#).app, "Background")
    }

    func testProcessStartWithOneDigitDay() {
        XCTAssertEqual(ClaudeSession.parseProcessStart("Fri Jan  1 09:05:00 2027"), ISO8601DateFormatter().date(from: "2027-01-01T09:05:00Z"))
    }

    func testBadSessionFiles() {
        XCTAssertNil(ClaudeSession(json: Data("{".utf8)))
        XCTAssertNil(ClaudeSession(json: Data(#"{"pid":1}"#.utf8)))
        let bare = ClaudeSession(json: Data(#"{"pid":1,"sessionId":"a","cwd":"/tmp/x"}"#.utf8))
        XCTAssertEqual(bare?.status, .idle)
        XCTAssertEqual(bare?.name, "x")
        XCTAssertEqual(session(status: "something new").status, .idle)
    }

    func testProjectFolder() {
        XCTAssertEqual(ClaudeSession.projectFolder(for: "/Users/me/work/ai-work"), "-Users-me-work-ai-work")
        XCTAssertEqual(ClaudeSession.projectFolder(for: "/a b/c.d_é"), "-a-b-c-d--")
    }

    func testActivity() {
        func activity(_ session: ClaudeSession, progress: TimeInterval? = nil, reset: Date? = nil) -> ClaudeSession.Activity {
            session.activity(now: now, lastProgress: progress.map { now.addingTimeInterval($0) }, stuckAfter: 1200, limitReset: reset)
        }
        XCTAssertEqual(activity(session(since: -100)), .working)
        XCTAssertEqual(activity(session(since: -1200)), .stuck)
        XCTAssertEqual(activity(session(since: -9000), progress: -60), .working)
        XCTAssertEqual(activity(session(status: "waiting", since: -9000)), .waiting)
        XCTAssertEqual(activity(session(status: "idle")), .idle)
        let reset = now.addingTimeInterval(60)
        XCTAssertEqual(activity(session(status: "idle"), reset: reset), .paused(until: reset))
        XCTAssertEqual(activity(session(status: "idle"), reset: now), .idle, "already reset")
    }

    func testLimitPause() {
        let limit = #"{"type":"assistant","isApiErrorMessage":true,"error":"rate_limit","quotaLimits":{"resetsAt":1798556400}}"#
        func reset(_ lines: String...) -> Date? { LimitPause.resetDate(inTail: Data(lines.joined(separator: "\n").utf8)) }
        XCTAssertEqual(reset(#"cut off"}"#, limit, #"{"type":"attachment"}"#, #"{"type":"system"}"#), Date(timeIntervalSince1970: 1_798_556_400))
        XCTAssertNil(reset(limit, #"{"type":"user"}"#), "the user went on")
        XCTAssertNil(reset(limit, #"{"type":"assistant"}"#))
        XCTAssertNil(reset(#"{"type":"assistant","isApiErrorMessage":true,"error":"authentication_failed"}"#))
        XCTAssertNil(reset(""))
    }

    func testPlanUsage() {
        let json = #"{"cachedUsageUtilization":{"fetchedAtMs":1798284449129,"utilization":{"five_hour":{"utilization":34.6,"resets_at":"2026-12-26T15:40:00+00:00"},"seven_day":{"utilization":81,"resets_at":"2026-12-29T15:00:00.123456+00:00"},"seven_day_opus":null}}}"#
        let usage = PlanUsage(claudeJSON: Data(json.utf8))
        XCTAssertEqual(usage?.fiveHour?.percent, 35)
        XCTAssertEqual(usage?.week?.percent, 81)
        XCTAssertNotNil(usage?.week?.resetsAt)
        let reset = ISO8601DateFormatter().date(from: "2026-12-26T15:40:00Z")!
        XCTAssertEqual(usage?.fiveHour?.current(at: reset).percent, 0)
        XCTAssertEqual(usage?.fiveHour?.current(at: reset.addingTimeInterval(-1)).percent, 35)
        XCTAssertNil(PlanUsage(claudeJSON: Data("{}".utf8)))
        XCTAssertNil(PlanUsage(claudeJSON: Data(#"{"cachedUsageUtilization":{"fetchedAtMs":1,"utilization":{}}}"#.utf8)))
    }

    func testEvents() {
        var detector = EventDetector()
        func look(_ session: ClaudeSession, _ activity: ClaudeSession.Activity) -> [WorkEvent] { detector.update(sessions: [(session, activity)], stuckAfter: 1200) }
        XCTAssertEqual(look(session(since: -600), .working), [], "nothing on the first look")
        XCTAssertEqual(look(session(status: "waiting", since: -300), .waiting), [.needsYou(sessionID: "a", name: "Add rules")])
        XCTAssertEqual(look(session(status: "waiting", since: -300), .waiting), [], "only once")
        XCTAssertEqual(look(session(since: -200), .working), [])
        XCTAssertEqual(look(session(since: -200), .stuck), [.stuck(sessionID: "a", name: "Add rules", after: 1200)])
        XCTAssertEqual(look(session(status: "idle"), .idle), [.finished(sessionID: "a", name: "Add rules", worked: 600)])
    }

    func testANewSessionThatAsksAtOnce() {
        var detector = EventDetector()
        let waiting = [(session: session(status: "waiting"), activity: ClaudeSession.Activity.waiting)]
        XCTAssertEqual(detector.update(sessions: [], stuckAfter: 1200), [])
        XCTAssertEqual(detector.update(sessions: waiting, stuckAfter: 1200), [.needsYou(sessionID: "a", name: "Add rules")])
        XCTAssertEqual(detector.update(sessions: waiting, stuckAfter: 1200), [], "only once")
        var fresh = EventDetector()
        XCTAssertEqual(fresh.update(sessions: waiting, stuckAfter: 1200), [], "nothing on the first look")
    }

    func testUsageWarnsOnceAlthoughTheResetTimeVaries() {
        var detector = EventDetector()
        func warnings(_ reset: TimeInterval) -> Int {
            detector.update(usage: PlanUsage(fetchedAt: now, fiveHour: .init(percent: 91, resetsAt: Date(timeIntervalSince1970: reset)), week: nil), threshold: 90, now: Date(timeIntervalSince1970: 0)).count
        }
        XCTAssertEqual([warnings(35999.8), warnings(36000.1), warnings(35999.9)], [1, 0, 0])
        XCTAssertEqual(warnings(36000 + 18000), 1, "the next window")
    }

    func testNoFinishEventForShortWorkOrALimit() {
        var detector = EventDetector()
        _ = detector.update(sessions: [(session(since: -30), .working)], stuckAfter: 1200)
        XCTAssertEqual(detector.update(sessions: [(session(status: "idle"), .idle)], stuckAfter: 1200), [])
        _ = detector.update(sessions: [(session(since: -900), .working)], stuckAfter: 1200)
        XCTAssertEqual(detector.update(sessions: [(session(status: "idle"), .paused(until: now))], stuckAfter: 1200), [])
        XCTAssertEqual(detector.update(sessions: [(session(status: "idle"), .idle)], stuckAfter: 1200), [])
    }

    func testUsageWarnsOncePerWindow() {
        var detector = EventDetector()
        let reset = now.addingTimeInterval(3600)
        let usage = PlanUsage(fetchedAt: now, fiveHour: .init(percent: 91, resetsAt: reset), week: .init(percent: 62, resetsAt: reset))
        XCTAssertEqual(detector.update(usage: usage, threshold: nil, now: now), [])
        XCTAssertEqual(detector.update(usage: usage, threshold: 90, now: now), [.usage(window: "5-hour limit", percent: 91, resetsAt: reset)])
        XCTAssertEqual(detector.update(usage: usage, threshold: 90, now: now), [])
        XCTAssertEqual(detector.update(usage: usage, threshold: 60, now: now).count, 1, "the week, once the limit is lower")
    }

    func testAsksForNewUsageWhenTheNumberIsOld() {
        func asks(_ reason: UsageRefresh.Reason, age: TimeInterval?) -> Bool {
            var refresh = UsageRefresh()
            return refresh.begin(reason, fetchedAt: age.map { now.addingTimeInterval(-$0) }, now: now)
        }
        XCTAssertFalse(asks(.panelOpened, age: 299))
        XCTAssertTrue(asks(.panelOpened, age: 300))
        XCTAssertFalse(asks(.working, age: 599))
        XCTAssertTrue(asks(.working, age: 600))
        XCTAssertTrue(asks(.panelOpened, age: nil), "Claude Code never saved a number")
    }

    func testAFailedUsageRefreshIsNotRepeatedAtOnce() {
        var refresh = UsageRefresh()
        let old = now.addingTimeInterval(-9000)
        XCTAssertTrue(refresh.begin(.working, fetchedAt: old, now: now))
        XCTAssertFalse(refresh.begin(.working, fetchedAt: old, now: now.addingTimeInterval(5)))
        XCTAssertFalse(refresh.begin(.panelOpened, fetchedAt: old, now: now.addingTimeInterval(299)))
        XCTAssertTrue(refresh.begin(.panelOpened, fetchedAt: old, now: now.addingTimeInterval(300)))
    }
}
