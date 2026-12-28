/// Decides whether the Mac may sleep. Pure, so every combination can be tested.
public struct SleepPolicy: Equatable, Sendable {
    public enum Hold: Equatable, Sendable {
        case awake
        /// Nothing keeps the Mac awake, and the app puts it to sleep after a delay.
        case sleepsSoon
        case macOSDecides
    }

    /// What the app has to set on the Mac.
    public struct Settings: Equatable, Sendable {
        /// Same as `caffeinate -i`.
        public var preventIdleSleep: Bool
        /// `pmset disablesleep`, the only thing that keeps a Mac awake with the lid closed.
        public var disableSleep: Bool

        public init(preventIdleSleep: Bool, disableSleep: Bool) {
            self.preventIdleSleep = preventIdleSleep
            self.disableSleep = disableSleep
        }
    }

    public var rules: SleepRules
    public var override: SleepOverride
    /// On battery below this percentage the rules let the Mac sleep.
    public var batteryFloor: Int
    /// The app may change `disablesleep` without a password. Without it, lid-closed rules can't work.
    public var canControlLid: Bool
    public var working: Bool

    public init(rules: SleepRules, override: SleepOverride, batteryFloor: Int, canControlLid: Bool, working: Bool) {
        self.rules = rules
        self.override = override
        self.batteryFloor = batteryFloor
        self.canControlLid = canControlLid
        self.working = working
    }

    public func isLowBattery(_ state: PowerState) -> Bool {
        guard state.onBattery, let percent = state.batteryPercent else { return false }
        return percent < batteryFloor
    }

    public func hold(in state: PowerState) -> Hold {
        if state.lidClosed && !canControlLid { return .macOSDecides }
        switch override {
        case .awake: return .awake
        case .normal: return .macOSDecides
        case .auto: break
        }
        let rule = rules[onBattery: state.onBattery, lidClosed: state.lidClosed]
        if rule == .normal { return .macOSDecides }
        if isLowBattery(state) { return .sleepsSoon }
        return rule == .always || working ? .awake : .sleepsSoon
    }

    /// `disablesleep` has to be on before the lid closes: afterwards the Mac is already asleep. So with the lid
    /// open it follows the rule for the closed lid. While that is on, macOS can't idle-sleep with the lid open.
    /// With the lid closed it stays on through the delay after Claude stops, in case Claude starts again.
    public func settings(in state: PowerState, sleepIsDisabled: Bool) -> Settings {
        let now = hold(in: state)
        guard state.lidClosed else {
            var closed = state
            closed.lidClosed = true
            return Settings(preventIdleSleep: now == .awake, disableSleep: hold(in: closed) == .awake)
        }
        let keep = now == .awake || (now == .sleepsSoon && sleepIsDisabled)
        return Settings(preventIdleSleep: keep, disableSleep: keep)
    }
}

/// When the app puts the Mac to sleep.
public enum SleepCountdown {
    /// Seconds left. Counts from whichever happened last: the hold ended, someone used the Mac, or it woke up.
    public static func remaining(delay: Double, sinceHoldEnded: Double, sinceUserInput: Double, sinceWake: Double) -> Double {
        max(0, delay - min(sinceHoldEnded, sinceUserInput, sinceWake))
    }
}
