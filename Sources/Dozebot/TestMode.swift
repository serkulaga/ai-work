import DozebotCore
import Foundation

/// `DOZEBOT_TEST=<folder>` runs a debug build against a pretend Mac and pretend Claude files, see `scripts/test-app.py`.
/// Whatever would change the Mac is written to `<folder>/actions.log` instead. A release build has none of this.
enum TestMode {
    struct Mac: Decodable {
        var onBattery: Bool
        var batteryPercent: Int?
        var lidClosed: Bool
        var sleepDisabled: Bool
        var idleSeconds: Double
        var otherApps: [String]
        var permissions: [String]

        private enum Key: CodingKey { case onBattery, batteryPercent, lidClosed, sleepDisabled, idleSeconds, otherApps, permissions }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            onBattery = try values.decodeIfPresent(Bool.self, forKey: .onBattery) ?? false
            batteryPercent = try values.decodeIfPresent(Int.self, forKey: .batteryPercent)
            lidClosed = try values.decodeIfPresent(Bool.self, forKey: .lidClosed) ?? false
            sleepDisabled = try values.decodeIfPresent(Bool.self, forKey: .sleepDisabled) ?? false
            idleSeconds = try values.decodeIfPresent(Double.self, forKey: .idleSeconds) ?? 0
            otherApps = try values.decodeIfPresent([String].self, forKey: .otherApps) ?? []
            permissions = try values.decodeIfPresent([String].self, forKey: .permissions) ?? []
        }
    }

    #if DEBUG
    static let folder = ProcessInfo.processInfo.environment["DOZEBOT_TEST"].map { URL(fileURLWithPath: $0) }
    #else
    static let folder: URL? = nil
    #endif

    static var isOn: Bool { folder != nil }

    static var mac: Mac? {
        guard let folder else { return nil }
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("mac.json")), let mac = try? JSONDecoder().decode(Mac.self, from: data) else {
            fatalError("mac.json is missing or wrong")
        }
        return mac
    }

    /// Settings of this run only, taken from `<folder>/settings.json`.
    static var defaults: UserDefaults {
        let defaults = MemoryDefaults()
        if let folder {
            defaults.set(try? Data(contentsOf: folder.appendingPathComponent("settings.json")), forKey: "settings")
            // As if the app had crashed after it turned sleep off.
            defaults.set(FileManager.default.fileExists(atPath: folder.appendingPathComponent("crashed").path), forKey: "turnedSleepOff")
        }
        return defaults
    }

    /// Returns false when the app runs for real.
    static func record(_ action: String) -> Bool {
        guard let folder else { return false }
        let file = folder.appendingPathComponent("actions.log")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? (old + action + "\n").write(to: file, atomically: true, encoding: .utf8)
        return true
    }
}

/// Leaves no file in the Preferences folder.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func set(_ value: Any?, forKey name: String) { values[name] = value }
    override func set(_ value: Bool, forKey name: String) { values[name] = value }
    override func bool(forKey name: String) -> Bool { values[name] as? Bool ?? false }
    override func data(forKey name: String) -> Data? { values[name] as? Data }
    override func string(forKey name: String) -> String? { values[name] as? String }
}
