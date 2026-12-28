import Darwin
import Foundation

/// Facts about another process, from the kernel.
struct RunningProcess {
    let start: Date
    let parent: pid_t

    init?(pid: pid_t) {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&query, u_int(query.count), &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        start = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
        parent = info.kp_eproc.e_ppid
    }
}

/// Runs a tool and waits until it ends. Returns the exit code and everything it printed.
/// Collects the output in a file: a pipe would stay open for as long as anything that the tool left running.
@discardableResult
func runTool(_ path: String, _ arguments: [String], directory: String? = nil, environment: [String: String]? = nil, timeout: TimeInterval = 60) -> (code: Int32, output: String) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("dozebot-\(UUID().uuidString)")
    guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]),
          let output = try? FileHandle(forWritingTo: file) else { return (-1, "Could not create a temporary file.") }
    defer {
        try? output.close()
        try? FileManager.default.removeItem(at: file)
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = output
    if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory) }
    if let environment { process.environment = environment }
    // Not waitUntilExit: on the main thread it lets timers fire in the middle of this.
    let ended = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in ended.signal() }
    do {
        try process.run()
    } catch {
        return (-1, error.localizedDescription)
    }
    if ended.wait(timeout: .now() + timeout) == .timedOut {
        process.terminate()
        if ended.wait(timeout: .now() + 3) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            ended.wait()
        }
    }
    return (process.terminationStatus, (try? String(decoding: Data(contentsOf: file), as: UTF8.self)) ?? "")
}
