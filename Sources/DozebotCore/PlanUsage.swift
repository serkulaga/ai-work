import Foundation

/// Plan usage as Claude Code last saved it in `~/.claude.json`.
public struct PlanUsage: Equatable, Sendable {
    public struct Window: Equatable, Sendable {
        public var percent: Int
        public var resetsAt: Date?

        public init(percent: Int, resetsAt: Date?) {
            self.percent = percent
            self.resetsAt = resetsAt
        }

        /// After the reset the saved number is out of date, and the new window starts at zero.
        public func current(at now: Date) -> Window {
            if let resetsAt, resetsAt <= now { return Window(percent: 0, resetsAt: nil) }
            return self
        }
    }

    public var fetchedAt: Date
    public var fiveHour: Window?
    public var week: Window?

    public init(fetchedAt: Date, fiveHour: Window?, week: Window?) {
        self.fetchedAt = fetchedAt
        self.fiveHour = fiveHour
        self.week = week
    }

    private struct File: Decodable {
        struct Cached: Decodable {
            struct Utilization: Decodable {
                struct Limit: Decodable {
                    var utilization: Double?
                    var resets_at: String?
                }
                var five_hour: Limit?
                var seven_day: Limit?
            }
            var fetchedAtMs: Double
            var utilization: Utilization
        }
        var cachedUsageUtilization: Cached?
    }

    public init?(claudeJSON: Data) {
        guard let cached = (try? JSONDecoder().decode(File.self, from: claudeJSON))?.cachedUsageUtilization else { return nil }
        func window(_ limit: File.Cached.Utilization.Limit?) -> Window? {
            guard let used = limit?.utilization else { return nil }
            return Window(percent: Int(used.rounded()), resetsAt: limit?.resets_at.flatMap(Self.parseDate))
        }
        fetchedAt = Date(timeIntervalSince1970: cached.fetchedAtMs / 1000)
        fiveHour = window(cached.utilization.five_hour)
        week = window(cached.utilization.seven_day)
        if fiveHour == nil && week == nil { return nil }
    }

    static func parseDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

/// Decides when to have Claude Code get new numbers. It rarely does that on its own.
public struct UsageRefresh: Sendable {
    public enum Reason: Sendable {
        case panelOpened
        /// For the usage warning, which should come on time while nobody looks.
        case working

        var oldest: TimeInterval { self == .panelOpened ? 300 : 600 }
    }

    private var lastTry: Date?

    public init() {}

    /// `true` if the numbers are too old. A try counts even if it fails, or it would be repeated every few seconds.
    public mutating func begin(_ reason: Reason, fetchedAt: Date?, now: Date) -> Bool {
        if let last = [fetchedAt, lastTry].compactMap({ $0 }).max(), now.timeIntervalSince(last) < reason.oldest { return false }
        lastTry = now
        return true
    }
}
