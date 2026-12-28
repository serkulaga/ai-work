import Foundation

/// Something worth a notification.
public enum WorkEvent: Equatable, Sendable {
    case finished(sessionID: String, name: String, worked: TimeInterval)
    case needsYou(sessionID: String, name: String)
    case stuck(sessionID: String, name: String, after: TimeInterval)
    case usage(window: String, percent: Int, resetsAt: Date?)
}

/// Compares each look at the sessions with the one before.
public struct EventDetector: Sendable {
    /// Shorter work isn't worth a notification.
    public static let shortestWork: TimeInterval = 60

    private struct Seen: Sendable {
        var activity: ClaudeSession.Activity
        var workingSince: Date?
    }

    private var seen: [String: Seen]?
    /// The reset time of the last window it warned about, for each limit.
    private var warnedUsage: [String: Date] = [:]

    public init() {}

    public mutating func update(sessions: [(session: ClaudeSession, activity: ClaudeSession.Activity)], stuckAfter: TimeInterval) -> [WorkEvent] {
        var events: [WorkEvent] = []
        var next: [String: Seen] = [:]
        for (session, activity) in sessions {
            let before = seen?[session.id]
            var workingSince = before?.workingSince
            switch activity {
            case .working, .stuck: workingSince = workingSince ?? session.statusSince
            // An answer to Claude continues the same work.
            case .waiting: break
            case .idle, .paused: workingSince = nil
            }
            next[session.id] = Seen(activity: activity, workingSince: workingSince)

            guard let before else {
                // On the first look everything is new. Later, a session that asks at once would go unnoticed.
                if seen != nil, activity == .waiting { events.append(.needsYou(sessionID: session.id, name: session.name)) }
                continue
            }
            guard before.activity != activity else { continue }
            switch activity {
            case .idle:
                guard let start = before.workingSince else { break }
                if case .paused = before.activity { break }
                let worked = session.statusSince.timeIntervalSince(start)
                if worked >= Self.shortestWork { events.append(.finished(sessionID: session.id, name: session.name, worked: worked)) }
            case .waiting: events.append(.needsYou(sessionID: session.id, name: session.name))
            case .stuck: events.append(.stuck(sessionID: session.id, name: session.name, after: stuckAfter))
            case .working, .paused: break
            }
        }
        seen = next
        return events
    }

    /// Warns once for each window. - Parameter threshold: `nil` turns it off.
    public mutating func update(usage: PlanUsage?, threshold: Int?, now: Date) -> [WorkEvent] {
        guard let usage, let threshold else { return [] }
        return [("5-hour limit", usage.fiveHour), ("Weekly limit", usage.week)].compactMap { name, window in
            guard let window = window?.current(at: now), window.percent >= threshold else { return nil }
            // The saved reset time of one window varies by fractions of a second.
            let reset = window.resetsAt ?? .distantPast
            if let warned = warnedUsage[name], abs(warned.timeIntervalSince(reset)) < 600 { return nil }
            warnedUsage[name] = reset
            return .usage(window: name, percent: window.percent, resetsAt: window.resetsAt)
        }
    }
}

/// What happened while the lid was closed.
public struct LidReport: Equatable, Sendable {
    /// Why no session works any more.
    public enum Stop: Equatable, Sendable {
        case finished, needsYou, limit, stuck

        /// - Parameter activities: of the sessions that worked with the lid closed. What needs the user counts most.
        public init(_ activities: [ClaudeSession.Activity]) {
            if activities.contains(.waiting) {
                self = .needsYou
            } else if activities.contains(.stuck) {
                self = .stuck
            } else if activities.contains(where: { if case .paused = $0 { return true } else { return false } }) {
                self = .limit
            } else {
                self = .finished
            }
        }

        var entry: String {
            switch self {
            case .finished: return "Claude finished"
            case .needsYou: return "Claude stopped to ask you"
            case .limit: return "Claude reached the plan limit"
            case .stuck: return "Claude stopped making progress"
            }
        }

        var title: String {
            switch self {
            case .finished: return "Claude finished"
            case .needsYou: return "Claude needs you"
            case .limit: return "Plan limit reached"
            case .stuck: return "A session looks stuck"
            }
        }
    }

    public struct Entry: Equatable, Sendable {
        public var date: Date
        public var text: String

        public init(date: Date, text: String) {
            self.date = date
            self.text = text
        }
    }

    public private(set) var entries: [Entry]
    public private(set) var stoppedAt: Date?
    public private(set) var stop: Stop?
    public let closedAt: Date
    public private(set) var openedAt: Date?

    /// - Parameter working: sessions at work when the lid closed.
    public init(closedAt: Date, working: Int) {
        self.closedAt = closedAt
        entries = [Entry(date: closedAt, text: "Lid closed, \(working) \(working == 1 ? "session" : "sessions") working")]
    }

    public mutating func workStopped(at date: Date, _ stop: Stop) {
        guard stoppedAt == nil else { return }
        stoppedAt = date
        self.stop = stop
        entries.append(Entry(date: date, text: stop.entry))
    }

    public mutating func workStarted(at date: Date) {
        guard stoppedAt != nil else { return }
        stoppedAt = nil
        stop = nil
        entries.append(Entry(date: date, text: "Claude started again"))
    }

    public mutating func slept(at date: Date) {
        // The Mac can wake briefly many times in one night.
        if entries.last?.text != "Mac went to sleep" { entries.append(Entry(date: date, text: "Mac went to sleep")) }
    }

    public mutating func opened(at date: Date) {
        openedAt = date
        entries.append(Entry(date: date, text: "You opened the lid"))
    }

    public var title: String { stop?.title ?? "Claude was still working" }

    /// `nil` if the Mac slept before Claude stopped: then there is no honest number.
    public var worked: TimeInterval? {
        guard let end = stoppedAt ?? openedAt else { return nil }
        let slept = entries.contains { $0.text == "Mac went to sleep" && $0.date < end }
        return slept ? nil : end.timeIntervalSince(closedAt)
    }
}
