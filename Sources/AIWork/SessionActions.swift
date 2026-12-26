import AIWorkCore
import AppKit

/// Brings the window of a session to the front.
@MainActor
enum SessionOpener {
    /// Editors that Claude Code's extension runs in, with the scheme of their links.
    private static let editors = ["com.microsoft.VSCode": "vscode", "com.microsoft.VSCodeInsiders": "vscode-insiders",
                                  "com.todesktop.230313mzl4w4u92": "cursor"]

    static func open(_ session: ClaudeSession) {
        guard let app = owner(of: session.pid) else {
            // A background session has no window. Its folder in Terminal is where `claude attach` works.
            openFolder(session.cwd, withApp: "com.apple.Terminal")
            return
        }
        guard let bundleID = app.bundleIdentifier, let scheme = editors[bundleID], let url = link(scheme: scheme, sessionID: session.id) else {
            app.activate(options: [.activateAllWindows])
            return
        }
        // First the window with this folder. The link then opens in the window that is in front.
        openFolder(session.cwd, withApp: bundleID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSWorkspace.shared.open(url) }
    }

    private static func link(scheme: String, sessionID: String) -> URL? {
        var link = URLComponents(string: "\(scheme)://anthropic.claude-code/open")
        link?.queryItems = [URLQueryItem(name: "session", value: sessionID)]
        return link?.url
    }

    private static func openFolder(_ path: String, withApp bundleID: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The app that a process runs in: its nearest ancestor with a Dock icon.
    private static func owner(of pid: pid_t) -> NSRunningApplication? {
        var current = pid
        for _ in 0..<20 {
            if let app = NSRunningApplication(processIdentifier: current), app.activationPolicy == .regular { return app }
            guard let parent = RunningProcess(pid: current)?.parent, parent > 1 else { return nil }
            current = parent
        }
        return nil
    }
}

/// Continues a session that a plan limit stopped.
enum TaskResumer {
    static let prompt = "The plan limit has reset. Continue where you stopped."

    /// Claude Code continues it in the background, with the permissions it always has: it still stops for approvals.
    static func resume(sessionID: String, cwd: String) -> (ok: Bool, message: String) {
        if TestMode.record("resume \(sessionID) in \(cwd)") { return (true, "") }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        guard let claude = folders.map({ "\($0)/claude" }).first(where: FileManager.default.isExecutableFile) else {
            return (false, "Claude Code's command line tool wasn't found.")
        }
        // An app opened from Finder has a bare PATH, and Claude's own tools need more.
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CLAUDE") }
        environment["PATH"] = (folders + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
        let result = runTool(claude, ["--bg", "--resume", sessionID, prompt], directory: cwd, environment: environment)
        return (result.code == 0, result.output.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
