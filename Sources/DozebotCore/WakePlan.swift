import Foundation

/// When to wake the Mac so that a task can continue after a plan limit.
public enum WakePlan {
    /// `pmset` can miss a time that is only seconds away.
    static let shortestNotice: TimeInterval = 30

    /// - Parameters:
    ///   - resets: when the limits of the chosen tasks reset.
    ///   - margin: from the reset to the moment when the app continues a task.
    /// - Returns: the reset to wake up for and the time to do it. `nil` if none is ahead.
    public static func next(resets: [Date], margin: TimeInterval, now: Date) -> (reset: Date, wake: Date)? {
        guard let reset = resets.filter({ $0.addingTimeInterval(margin) > now }).min() else { return nil }
        return (reset, max(reset.addingTimeInterval(margin), now.addingTimeInterval(shortestNotice)))
    }
}
