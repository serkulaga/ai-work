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
    private var warnedUsage: Set<String> = []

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

            guard let before, before.activity != activity else { continue }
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
            let key = "\(name) \(Int((window.resetsAt?.timeIntervalSince1970 ?? 0) / 600))"
            guard warnedUsage.insert(key).inserted else { return nil }
            return .usage(window: name, percent: window.percent, resetsAt: window.resetsAt)
        }
    }
}

/// What happened while the lid was closed.
public struct LidReport: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var date: Date
        public var text: String

        public init(date: Date, text: String) {
            self.date = date
            self.text = text
        }
    }

    public private(set) var entries: [Entry]
    public private(set) var finishedAt: Date?
    public let closedAt: Date
    public private(set) var openedAt: Date?

    /// - Parameter working: sessions at work when the lid closed.
    public init(closedAt: Date, working: Int) {
        self.closedAt = closedAt
        entries = [Entry(date: closedAt, text: "Lid closed, \(working) \(working == 1 ? "session" : "sessions") working")]
    }

    public mutating func workStopped(at date: Date) {
        guard finishedAt == nil else { return }
        finishedAt = date
        entries.append(Entry(date: date, text: "Claude stopped working"))
    }

    public mutating func workStarted(at date: Date) {
        guard finishedAt != nil else { return }
        finishedAt = nil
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

    public var title: String { finishedAt == nil ? "Claude was still working" : "Claude finished" }

    /// `nil` if the Mac slept before Claude finished: then there is no honest number.
    public var worked: TimeInterval? {
        guard let end = finishedAt ?? openedAt else { return nil }
        let slept = entries.contains { $0.text == "Mac went to sleep" && $0.date < end }
        return slept ? nil : end.timeIntervalSince(closedAt)
    }
}
