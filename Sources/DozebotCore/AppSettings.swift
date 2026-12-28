import Foundation

public enum AfterLimit: String, Codable, CaseIterable, Sendable {
    case nothing
    case chosen
    case all
}

/// Everything in the Settings window.
public struct AppSettings: Codable, Equatable, Sendable {
    public var rules = SleepRules()
    public var sleepDelayMinutes = 5
    public var batteryFloor = 20
    public var waitingCountsAsWork = false
    public var stuckMinutes = 20
    public var afterLimit = AfterLimit.chosen
    public var showSessions = true
    public var showUsage = true
    public var notifyFinished = true
    public var notifyNeedsYou = true
    public var notifyStuck = true
    /// 0 turns the warning off.
    public var usageWarning = 90
    public var warnBeforeSleep = true

    public init() {}

    /// Settings saved by another version may miss a value or have one that is unknown here. Those get the default.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let saved = try? values.decode(T.self, forKey: key) { value = saved }
        }
        read(.rules, &rules)
        read(.sleepDelayMinutes, &sleepDelayMinutes)
        read(.batteryFloor, &batteryFloor)
        read(.waitingCountsAsWork, &waitingCountsAsWork)
        read(.stuckMinutes, &stuckMinutes)
        read(.afterLimit, &afterLimit)
        read(.showSessions, &showSessions)
        read(.showUsage, &showUsage)
        read(.notifyFinished, &notifyFinished)
        read(.notifyNeedsYou, &notifyNeedsYou)
        read(.notifyStuck, &notifyStuck)
        read(.usageWarning, &usageWarning)
        read(.warnBeforeSleep, &warnBeforeSleep)
    }
}
