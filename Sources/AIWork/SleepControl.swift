import AIWorkCore
import Foundation

/// Changes how the Mac sleeps.
@MainActor
final class SleepControl {
    /// The same thing `caffeinate -i` holds. macOS drops it when the app quits.
    private var activity: NSObjectProtocol?
    /// `sudo` refused although the permission file is there, for example after someone edited it.
    private var lidPermissionFailed = false

    var canControlLid: Bool { !lidPermissionFailed && Self.has(.lid) }
    var canWake: Bool { Self.has(.wake) }

    static func has(_ permission: AdminPermission) -> Bool {
        TestMode.mac?.permissions.contains("\(permission)") ?? FileManager.default.fileExists(atPath: permission.file)
    }

    func apply(_ settings: SleepPolicy.Settings) {
        if settings.preventIdleSleep, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "AI Work: Claude is working")
        } else if !settings.preventIdleSleep, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
        if canControlLid, settings.disableSleep != PowerMonitor.isSleepDisabled() { setSleepDisabled(settings.disableSleep) }
    }

    func sleepNow() {
        apply(.init(preventIdleSleep: false, disableSleep: false))
        if !TestMode.record("pmset sleepnow") { runTool(Pmset.path, ["sleepnow"]) }
    }

    /// `disablesleep` outlives the app, so it has to be off before the app quits.
    func restoreNormalSleep() { apply(.init(preventIdleSleep: false, disableSleep: false)) }

    @discardableResult
    func scheduleWake(at date: Date) -> Bool {
        guard canWake else { return false }
        return sudo(Pmset.scheduleWake(at: date))
    }

    private func setSleepDisabled(_ disabled: Bool) {
        if !sudo(Pmset.disableSleep(disabled)) { lidPermissionFailed = true }
    }

    /// `-n` never asks for a password: it fails instead.
    private func sudo(_ arguments: [String]) -> Bool {
        if TestMode.record("sudo pmset \(arguments.joined(separator: " "))") { return true }
        let result = runTool("/usr/bin/sudo", ["-n", Pmset.path] + arguments)
        if result.code != 0 { NSLog("AI Work: pmset %@ failed: %@", arguments.joined(separator: " "), result.output) }
        return result.code == 0
    }

    // MARK: Permissions

    enum Failure: LocalizedError {
        case cancelled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .cancelled: return "Cancelled."
            case .failed(let message): return message
            }
        }
    }

    func allow(_ permission: AdminPermission) throws {
        guard let script = permission.installScript(user: NSUserName()) else {
            throw Failure.failed("Your macOS user name has characters that can't be used in a permission rule.")
        }
        try runAsAdmin(script)
        guard Self.has(permission) else { throw Failure.failed("macOS did not save the permission.") }
        if permission == .lid { lidPermissionFailed = false }
    }

    func remove(_ permission: AdminPermission) throws {
        if permission == .lid { restoreNormalSleep() }
        try runAsAdmin(permission.removeScript)
    }

    func restoreSleepAsAdmin() throws { try runAsAdmin(AdminPermission.restoreSleepScript) }

    private func runAsAdmin(_ source: String) throws {
        if TestMode.record("admin \(source)") { return }
        guard let script = NSAppleScript(source: source) else { throw Failure.failed("Could not prepare the command.") }
        var error: NSDictionary?
        _ = script.executeAndReturnError(&error)
        guard let error else { return }
        // -128 is "User canceled" in the password dialog.
        if error[NSAppleScript.errorNumber] as? Int == -128 { throw Failure.cancelled }
        throw Failure.failed(error[NSAppleScript.errorMessage] as? String ?? "The command failed.")
    }
}
