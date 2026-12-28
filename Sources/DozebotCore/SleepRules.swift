/// The part of the Mac's state that the sleep rules depend on.
public struct PowerState: Equatable, Sendable {
    public var onBattery: Bool
    /// `nil` on a Mac without a battery.
    public var batteryPercent: Int?
    /// Closed and not in use with an external display.
    public var lidClosed: Bool

    public init(onBattery: Bool, batteryPercent: Int?, lidClosed: Bool) {
        self.onBattery = onBattery
        self.batteryPercent = batteryPercent
        self.lidClosed = lidClosed
    }
}

public enum SleepRule: String, Codable, CaseIterable, Sendable {
    /// macOS decides, by its own settings.
    case normal
    /// Awake while Claude works. Once it stops, the app puts the Mac to sleep.
    case whileWorking
    case always
}

/// One rule for each combination of power and lid.
public struct SleepRules: Codable, Equatable, Sendable {
    public var chargerOpen: SleepRule = .whileWorking
    public var chargerClosed: SleepRule = .whileWorking
    public var batteryOpen: SleepRule = .whileWorking
    public var batteryClosed: SleepRule = .normal

    public init() {}

    public subscript(onBattery onBattery: Bool, lidClosed lidClosed: Bool) -> SleepRule {
        get {
            switch (onBattery, lidClosed) {
            case (false, false): return chargerOpen
            case (false, true): return chargerClosed
            case (true, false): return batteryOpen
            case (true, true): return batteryClosed
            }
        }
        set {
            switch (onBattery, lidClosed) {
            case (false, false): chargerOpen = newValue
            case (false, true): chargerClosed = newValue
            case (true, false): batteryOpen = newValue
            case (true, true): batteryClosed = newValue
            }
        }
    }
}

/// The switch at the top of the panel.
public enum SleepOverride: String, Codable, CaseIterable, Sendable {
    /// Follow the rules.
    case auto
    case awake
    case normal
}
