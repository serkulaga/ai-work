import Foundation

public enum Durations {
    /// "12 min", "2 h 4 min", "3 days".
    public static func text(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "under 1 min" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "\(hours) h" : "\(hours) h \(minutes % 60) min" }
        return hours / 24 == 1 ? "1 day" : "\(hours / 24) days"
    }

    /// The same without minutes after the first hour, for narrow places.
    public static func short(_ seconds: TimeInterval) -> String {
        seconds < 3600 ? text(seconds) : text((seconds / 3600).rounded(.down) * 3600)
    }
}

/// The robot in the menu bar. Its shape shows the state.
public enum RobotState: String, CaseIterable, Sendable {
    /// Eyes closed.
    case canSleep
    /// Eyes open.
    case awakeLidOpen
    /// Filled.
    case awakeLidClosed
    /// Filled, with a dot.
    case needsYou
}

public struct SessionSummary: Equatable, Sendable {
    public var working = 0
    public var waiting = 0
    /// How long the longest stuck session has made no progress.
    public var stuckFor: TimeInterval?
    /// The next plan limit reset that a paused session waits for.
    public var pausedUntil: Date?

    public init(working: Int = 0, waiting: Int = 0, stuckFor: TimeInterval? = nil, pausedUntil: Date? = nil) {
        self.working = working
        self.waiting = waiting
        self.stuckFor = stuckFor
        self.pausedUntil = pausedUntil
    }
}

/// What the panel says about the Mac: the headline and what happens next.
public struct PanelText: Equatable, Sendable {
    public enum Tone: Sendable { case plain, awake, sleep }

    public struct Fact: Equatable, Identifiable, Sendable {
        public var label: String
        public var value: String
        public var tone: Tone
        public var id: String { label }

        public init(_ label: String, _ value: String, _ tone: Tone = .plain) {
            self.label = label
            self.value = value
            self.tone = tone
        }
    }

    public var title: String
    public var detail: String
    public var robot: RobotState
    public var facts: [Fact]

    /// - Parameters:
    ///   - heldBy: other apps that keep the Mac awake.
    ///   - clock: turns a date into text, such as "18:40".
    public init(policy: SleepPolicy, power: PowerState, sessions: SessionSummary, delay: TimeInterval, heldBy: [String] = [],
                clock: (Date) -> String) {
        let hold = policy.hold(in: power)
        let lowBattery = policy.override == .auto && hold == .sleepsSoon && policy.isLowBattery(power)

        if sessions.waiting > 0 {
            title = "Claude needs you"
            detail = sessions.waiting == 1 ? "1 session is waiting for an answer" : "\(sessions.waiting) sessions are waiting for an answer"
        } else if let stuckFor = sessions.stuckFor {
            title = "A session looks stuck"
            detail = "No progress for \(Durations.text(stuckFor))"
        } else if let until = sessions.pausedUntil, sessions.working == 0 {
            title = "Plan limit reached"
            detail = "Claude can work again at \(clock(until))"
        } else if hold == .awake {
            title = "Staying awake"
            if policy.override == .awake {
                detail = "Until you switch back to Auto"
            } else if sessions.working > 0 {
                detail = sessions.working == 1 ? "Claude is working in 1 session" : "Claude is working in \(sessions.working) sessions"
            } else {
                detail = "Your rule here is Always awake"
            }
        } else if lowBattery {
            title = "Sleep is allowed"
            detail = "Battery is at \(power.batteryPercent ?? 0)%, your limit is \(policy.batteryFloor)%"
        } else if hold == .sleepsSoon {
            title = "Ready to sleep"
            detail = "Claude has no active work"
        } else {
            title = "Normal sleep"
            detail = policy.override == .normal ? "macOS decides, even if Claude is working" : "Your rule here lets macOS decide"
        }

        var closed = power
        closed.lidClosed = true
        if sessions.waiting > 0 || sessions.stuckFor != nil {
            robot = .needsYou
        } else if hold == .awake {
            robot = policy.hold(in: closed) == .awake ? .awakeLidClosed : .awakeLidOpen
        } else {
            robot = .canSleep
        }

        facts = Self.facts(policy: policy, power: power, sessions: sessions, delay: delay, heldBy: heldBy, hold: hold, lowBattery: lowBattery)
    }

    private static func facts(policy: SleepPolicy, power: PowerState, sessions: SessionSummary, delay: TimeInterval,
                              heldBy: [String], hold: SleepPolicy.Hold, lowBattery: Bool) -> [Fact] {
        let source = power.onBattery ? "On battery\(power.batteryPercent.map { " \($0)%" } ?? "")" : "On charger"
        var facts = [Fact("Now", "\(source), lid \(power.lidClosed ? "closed" : "open")")]

        func outcome(_ label: String, _ change: (inout PowerState) -> Void) -> Fact {
            var state = power
            change(&state)
            switch policy.hold(in: state) {
            case .awake: return Fact(label, policy.override == .auto && policy.working ? "Keeps working" : "Stays awake", .awake)
            case .sleepsSoon: return Fact(label, state.lidClosed ? "Sleeps" : "Sleeps when idle", .sleep)
            case .macOSDecides: return Fact(label, state.lidClosed ? "Sleeps" : "macOS decides", .sleep)
            }
        }
        var leave = Fact("If you leave the Mac", hold == .macOSDecides ? "macOS decides" : "Sleeps after \(Durations.text(delay))", .sleep)
        if hold == .sleepsSoon, !power.lidClosed, let app = heldBy.first { leave.value = "Kept awake by \(app)" }
        let switchPower = power.onBattery ? "If you plug in" : "If you unplug"

        if power.lidClosed {
            facts.append(hold == .awake ? outcome(switchPower) { $0.onBattery.toggle() } : leave)
        } else if hold == .awake {
            facts.append(outcome("If you close the lid") { $0.lidClosed = true })
            if power.batteryPercent != nil {
                facts.append(outcome(switchPower) { $0.onBattery.toggle() })
                facts.append(outcome("If you do both") { $0.onBattery.toggle(); $0.lidClosed = true })
            }
        } else {
            facts.append(leave)
            facts.append(outcome("If you close the lid") { $0.lidClosed = true })
            if lowBattery {
                facts.append(outcome(switchPower) { $0.onBattery.toggle() })
            } else if hold == .sleepsSoon {
                facts.append(Fact(sessions.waiting > 0 ? "If you answer" : sessions.stuckFor != nil ? "If it makes progress" : "If Claude starts again", "Stays awake", .awake))
            }
        }
        return facts
    }
}
