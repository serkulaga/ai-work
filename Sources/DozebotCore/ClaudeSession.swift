import Foundation

/// A Claude Code session, read from `~/.claude/sessions/<pid>.json`.
public struct ClaudeSession: Equatable, Identifiable, Sendable {
    public enum Status: Equatable, Sendable { case working, waiting, idle }

    public enum Activity: Equatable, Sendable {
        case working
        /// Needs an answer from the user, such as an approval.
        case waiting
        case idle
        /// Says it is working but has made no progress for a while.
        case stuck
        /// Stopped by a plan limit.
        case paused(until: Date)
    }

    public var id: String
    public var pid: Int32
    public var name: String
    public var cwd: String
    public var status: Status
    public var statusSince: Date
    public var entrypoint: String
    public var isBackground: Bool
    public var version: String?
    /// When the process started, to notice a pid that now belongs to another program.
    public var processStart: Date?

    public var project: String { (cwd as NSString).lastPathComponent }

    public var app: String {
        if isBackground { return "Background" }
        switch entrypoint {
        case "claude-vscode": return "VS Code"
        case "claude-desktop": return "Claude app"
        case "cli": return "Terminal"
        default: return "Claude Code"
        }
    }

    private struct File: Decodable {
        var pid: Int32
        var sessionId: String
        var cwd: String
        var name: String?
        var status: String?
        var statusUpdatedAt: Double?
        var updatedAt: Double?
        var startedAt: Double?
        var entrypoint: String?
        var kind: String?
        var version: String?
        var procStart: String?
    }

    /// `nil` if the file isn't a session. Claude Code doesn't document this file, so unknown values are ignored.
    public init?(json: Data) {
        guard let file = try? JSONDecoder().decode(File.self, from: json) else { return nil }
        id = file.sessionId
        pid = file.pid
        cwd = file.cwd
        let trimmed = file.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = trimmed.isEmpty ? (file.cwd as NSString).lastPathComponent : trimmed
        switch file.status {
        case "busy": status = .working
        case "waiting": status = .waiting
        default: status = .idle
        }
        statusSince = Date(timeIntervalSince1970: (file.statusUpdatedAt ?? file.updatedAt ?? file.startedAt ?? 0) / 1000)
        entrypoint = file.entrypoint ?? ""
        isBackground = file.kind == "bg"
        version = file.version
        processStart = file.procStart.flatMap(Self.parseProcessStart)
    }

    /// "Sat Dec 26 11:27:30 2026", in UTC.
    static func parseProcessStart(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter.date(from: text.split(separator: " ").joined(separator: " "))
    }

    /// Where Claude Code keeps this session: `~/.claude/projects/<folder>/<id>.jsonl`.
    public var projectFolder: String { Self.projectFolder(for: cwd) }

    static func projectFolder(for cwd: String) -> String {
        String(cwd.unicodeScalars.map { scalar -> Character in
            let isPlain = scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)
            return isPlain ? Character(scalar) : "-"
        })
    }

    /// - Parameter lastProgress: the last time the session wrote anything, or the user chose to keep waiting.
    public func activity(now: Date, lastProgress: Date?, stuckAfter: TimeInterval, limitReset: Date?) -> Activity {
        switch status {
        case .waiting: return .waiting
        case .working:
            let progress = max(statusSince, lastProgress ?? .distantPast)
            return now.timeIntervalSince(progress) >= stuckAfter ? .stuck : .working
        case .idle:
            if let limitReset, limitReset > now { return .paused(until: limitReset) }
            return .idle
        }
    }
}

/// Finds out from the end of a session file whether a plan limit stopped it.
public enum LimitPause {
    private struct Entry: Decodable {
        struct Quota: Decodable { var resetsAt: Double? }
        var type: String?
        var error: String?
        var isApiErrorMessage: Bool?
        var isSidechain: Bool?
        var quotaLimits: Quota?
    }

    /// The reset time, if the last message in `tail` is a limit error. The first line may be cut off.
    public static func resetDate(inTail tail: Data) -> Date? {
        let decoder = JSONDecoder()
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let entry = try? decoder.decode(Entry.self, from: Data(line)), entry.isSidechain != true,
                  entry.type == "assistant" || entry.type == "user" else { continue }
            guard entry.isApiErrorMessage == true, entry.error == "rate_limit",
                  let reset = entry.quotaLimits?.resetsAt else { return nil }
            return Date(timeIntervalSince1970: reset)
        }
        return nil
    }
}
