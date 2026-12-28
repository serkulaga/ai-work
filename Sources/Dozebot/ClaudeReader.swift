import DozebotCore
import Foundation

struct SessionInfo: Sendable {
    var session: ClaudeSession
    var lastProgress: Date?
    /// Set if a plan limit stopped the session. Can be in the past.
    var limitReset: Date?
}

struct ClaudeSnapshot: Sendable {
    var sessions: [SessionInfo] = []
    var usage: PlanUsage?
}

/// Reads what Claude Code keeps on this Mac. Never writes there.
actor ClaudeReader {
    private let home: URL
    private var usageCache: (modified: Date, usage: PlanUsage?)?
    private var limitCache: [String: (modified: Date, reset: Date?)] = [:]
    private var transcripts: [String: URL] = [:]
    private let files = FileManager.default

    /// - Parameter home: the folder with `.claude` and `.claude.json`.
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    func snapshot() -> ClaudeSnapshot {
        let folder = home.appendingPathComponent(".claude/sessions")
        let found = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var newest: [String: ClaudeSession] = [:]
        for file in found where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let session = ClaudeSession(json: data), Self.isRunning(session) else { continue }
            if let other = newest[session.id], other.statusSince > session.statusSince { continue }
            newest[session.id] = session
        }
        let sessions = newest.values.map { session -> SessionInfo in
            let transcript = transcript(id: session.id, folder: session.projectFolder)
            return SessionInfo(session: session, lastProgress: session.status == .working ? transcript.flatMap(lastProgress) : nil,
                               limitReset: session.status == .idle ? transcript.flatMap(limitReset) : nil)
        }
        return ClaudeSnapshot(sessions: sessions, usage: usage())
    }

    /// The limit that stopped this session, if nothing happened in it since. Works after its window was closed too.
    func limitReset(id: String, folder: String) -> Date? { transcript(id: id, folder: folder).flatMap(limitReset) }

    /// Claude Code can crash and leave its file behind, and macOS gives the pid to another program later.
    private static func isRunning(_ session: ClaudeSession) -> Bool {
        guard let process = RunningProcess(pid: session.pid) else { return false }
        guard let start = session.processStart else { return true }
        return abs(process.start.timeIntervalSince(start)) < 3
    }

    private func transcript(id: String, folder: String) -> URL? {
        if let known = transcripts[id], files.fileExists(atPath: known.path) { return known }
        let projects = home.appendingPathComponent(".claude/projects")
        var candidates = [projects.appendingPathComponent(folder)]
        // Claude Code shortens long folder names, and a session can move to another folder.
        if !files.fileExists(atPath: candidates[0].appendingPathComponent("\(id).jsonl").path) {
            candidates = (try? files.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        }
        let match = candidates.map { $0.appendingPathComponent("\(id).jsonl") }.first { files.fileExists(atPath: $0.path) }
        transcripts[id] = match
        return match
    }

    private func modified(_ url: URL) -> Date? {
        (try? files.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Subagents write to files of their own, next to the session. Those of a workflow are in folders further down.
    private func lastProgress(_ transcript: URL) -> Date? {
        let subagents = transcript.deletingPathExtension().appendingPathComponent("subagents")
        let children = files.enumerator(at: subagents, includingPropertiesForKeys: [.contentModificationDateKey])?.compactMap { $0 as? URL } ?? []
        return (children.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate } + [modified(transcript)].compactMap { $0 }).max()
    }

    private func limitReset(_ transcript: URL) -> Date? {
        guard let modified = modified(transcript) else { return nil }
        if let cached = limitCache[transcript.path], cached.modified == modified { return cached.reset }
        guard let file = try? FileHandle(forReadingFrom: transcript) else { return nil }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > 65536 ? size - 65536 : 0)
        let reset = LimitPause.resetDate(inTail: (try? file.readToEnd()) ?? Data())
        limitCache[transcript.path] = (modified, reset)
        return reset
    }

    private func usage() -> PlanUsage? {
        let url = home.appendingPathComponent(".claude.json")
        guard let modified = modified(url) else { return nil }
        if let usageCache, usageCache.modified == modified { return usageCache.usage }
        let usage = (try? Data(contentsOf: url)).flatMap(PlanUsage.init(claudeJSON:))
        usageCache = (modified, usage)
        return usage
    }
}
