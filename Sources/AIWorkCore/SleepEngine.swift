import Foundation

/// Turns what the app sees every few seconds into what it has to do. No clock and no system calls of its own.
public struct SleepEngine: Sendable {
    public struct Input: Sendable {
        public var now: Date
        public var power: PowerState
        public var policy: SleepPolicy
        /// `pmset disablesleep` as it is now.
        public var sleepIsDisabled: Bool
        public var sinceUserInput: TimeInterval
        /// Another app keeps the Mac awake: a video, a call, a backup.
        public var heldByOthers: Bool
        /// The user or another tool turned sleep off in macOS. That isn't this app's to undo.
        public var sleepIsOffElsewhere: Bool
        /// From the end of the work to sleep.
        public var delay: TimeInterval

        public init(now: Date, power: PowerState, policy: SleepPolicy, sleepIsDisabled: Bool, sinceUserInput: TimeInterval,
                    heldByOthers: Bool, sleepIsOffElsewhere: Bool = false, delay: TimeInterval) {
            self.now = now
            self.power = power
            self.policy = policy
            self.sleepIsDisabled = sleepIsDisabled
            self.sinceUserInput = sinceUserInput
            self.heldByOthers = heldByOthers
            self.sleepIsOffElsewhere = sleepIsOffElsewhere
            self.delay = delay
        }
    }

    public struct Output: Equatable, Sendable {
        public var settings: SleepPolicy.Settings
        /// Say that the Mac sleeps in a minute.
        public var warn = false
        /// The warning is no longer true: Claude or the user is back.
        public var withdrawWarning = false
        public var sleep = false
    }

    static let warningTime: TimeInterval = 60
    /// A gap this long between two steps means that the Mac slept.
    static let sleepGap: TimeInterval = 60
    /// After a lid-closed rule ends, macOS gets this long to sleep by itself.
    static let closedGrace: TimeInterval = 10

    private var hold: SleepPolicy.Hold?
    private var quietSince = Date.distantPast
    private var wokeAt = Date.distantPast
    private var lastStep: Date?
    private var warned = false
    private var releasedAt: Date?
    private var sleepRequestedAt: Date?

    public init() {}

    public mutating func woke(at date: Date) { wokeAt = date }

    public mutating func step(_ input: Input) -> Output {
        let now = input.now
        let hadWarned = warned
        if lastStep.map({ now.timeIntervalSince($0) > Self.sleepGap }) ?? true { wokeAt = now }
        lastStep = now

        let newHold = input.policy.hold(in: input.power)
        // With the lid closed macOS ignores other apps too.
        let held = input.sleepIsOffElsewhere || (input.heldByOthers && !input.power.lidClosed)
        if newHold != hold || held { quietSince = now }
        hold = newHold

        var output = Output(settings: input.policy.settings(in: input.power, sleepIsDisabled: input.sleepIsDisabled))

        if input.power.lidClosed && newHold == .macOSDecides {
            if input.sleepIsDisabled && !input.sleepIsOffElsewhere { releasedAt = releasedAt ?? now }
        } else {
            releasedAt = nil
        }

        if newHold == .sleepsSoon && !held {
            let remaining = SleepCountdown.remaining(delay: input.delay, sinceHoldEnded: now.timeIntervalSince(quietSince),
                                                     sinceUserInput: input.sinceUserInput, sinceWake: now.timeIntervalSince(wokeAt))
            if remaining <= 0 {
                output.sleep = true
            } else if remaining <= Self.warningTime {
                output.warn = !warned
                warned = true
            } else {
                warned = false
            }
        } else {
            warned = false
            if let releasedAt, now.timeIntervalSince(releasedAt) >= Self.closedGrace, input.sinceUserInput >= Self.closedGrace {
                output.sleep = true
            }
        }

        output.withdrawWarning = hadWarned && !warned
        if output.sleep {
            // The Mac needs a moment to fall asleep. Don't ask again meanwhile.
            if let sleepRequestedAt, now.timeIntervalSince(sleepRequestedAt) < Self.sleepGap {
                output.sleep = false
            } else {
                sleepRequestedAt = now
                releasedAt = nil
            }
        }
        return output
    }
}
