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

/// Runs a tool and waits for it. Returns the exit code and everything it printed.
/// - Parameter timeout: ends the tool after this many seconds.
@discardableResult
func runTool(_ path: String, _ arguments: [String], directory: String? = nil, environment: [String: String]? = nil, timeout: TimeInterval? = nil) -> (code: Int32, output: String) {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe
    if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory) }
    if let environment { process.environment = environment }
    do {
        try process.run()
    } catch {
        return (-1, error.localizedDescription)
    }
    if let timeout {
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}
