import Foundation

/// The `pmset` commands the app needs.
public enum Pmset {
    public static let path = "/usr/bin/pmset"

    public static func disableSleep(_ disabled: Bool) -> [String] { ["-a", "disablesleep", disabled ? "1" : "0"] }

    /// `pmset` reads the date in the Mac's own time zone.
    public static func scheduleWake(at date: Date, timeZone: TimeZone = .current) -> [String] { ["schedule", "wake", time(date, timeZone)] }

    public static func cancelWake(at date: Date, timeZone: TimeZone = .current) -> [String] { ["schedule", "cancel", "wake", time(date, timeZone)] }

    private static func time(_ date: Date, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MM/dd/yy HH:mm:ss"
        return formatter.string(from: date)
    }
}

/// A permission to run a few exact `pmset` commands as root without a password: one file in `/etc/sudoers.d`.
public enum AdminPermission: String, CaseIterable, Sendable {
    case lid
    case wake

    /// Named after AI Work, as the app was called before 0.3.0, so that a permission given then keeps working.
    public var file: String { "/etc/sudoers.d/ai-work-\(rawValue)" }

    var commands: [String] {
        switch self {
        case .lid:
            return [false, true].map { ([Pmset.path] + Pmset.disableSleep($0)).joined(separator: " ") }
        case .wake:
            // Only a date fits this pattern. sudoers wants ":" escaped.
            let two = "[0-9][0-9]"
            return ["wake", "cancel wake"].map { "\(Pmset.path) schedule \($0) \(two)/\(two)/\(two) \(two)\\:\(two)\\:\(two)" }
        }
    }

    /// `nil` for a user name that could change the meaning of the rule.
    public func rule(user: String) -> String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard !user.isEmpty, user != "ALL", user.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return "\(user) ALL=(root) NOPASSWD: " + commands.joined(separator: ", ")
    }

    /// Checks the rule with `visudo` before it goes live: a broken file there can lock `sudo` for everyone.
    public func installScript(user: String) -> String? {
        guard let rule = rule(user: user) else { return nil }
        let shell = "t=$(/usr/bin/mktemp) && /usr/bin/printf '%s\\n' '\(rule)' > \"$t\" && /usr/sbin/visudo -cqf \"$t\""
            + " && /usr/bin/install -m 0440 -o root -g wheel \"$t\" \(file); s=$?; /bin/rm -f \"$t\"; exit $s"
        return Self.adminScript(shell, prompt: self == .lid
            ? "Dozebot wants to control sleep with the lid closed."
            : "Dozebot wants to wake this Mac when a plan limit resets.")
    }

    public var removeScript: String {
        Self.adminScript("/bin/rm -f \(file)", prompt: "Dozebot wants to remove its permission.")
    }

    /// For when sleep was left off and the app has no permission to turn it back on.
    public static var restoreSleepScript: String {
        adminScript(([Pmset.path] + Pmset.disableSleep(false)).joined(separator: " "), prompt: "Dozebot wants to turn normal sleep back on.")
    }

    /// macOS shows its own password dialog; the app never sees the password.
    static func adminScript(_ shell: String, prompt: String) -> String {
        "do shell script \(quoted(shell)) with prompt \(quoted(prompt)) with administrator privileges"
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
