import Foundation

/// Where the Usage Keeper sync stands: when it last worked, what has gone wrong since, and when it
/// tries next. Decides how soon a failed sync is retried and when a failure is worth showing.
///
/// A network blip should pass unseen: a failed sync is retried after 30 s, then twice as long each
/// time up to the normal interval, and the menu only warns once two syncs in a row have failed. A
/// refused password is shown at once and retried at the normal pace, since retrying soon will not
/// fix it.
public struct SyncStatus: Equatable, Sendable {
    public enum Failure: Equatable, Sendable {
        /// Usage Keeper refused the password.
        case refused
        /// Anything else, such as a timeout, no network, or a server error; these usually pass.
        case other(String)
    }

    public private(set) var lastSuccess: Date?
    /// What went wrong in the latest sync, while syncs keep failing; nil once one works.
    public private(set) var failure: Failure?
    public private(set) var failedAt: Date?
    public private(set) var failuresInARow = 0
    /// When the next sync starts; nil while one is running or before the first.
    public private(set) var nextAttempt: Date?
    public private(set) var syncing = false

    /// How often a healthy sync runs.
    public static let interval: TimeInterval = 300
    public static let firstRetry: TimeInterval = 30
    /// How many syncs in a row must fail before the menu warns.
    public static let warnAfter = 2

    public init() {}

    public mutating func began() {
        syncing = true
        nextAttempt = nil
    }

    /// Returns how long to wait before the next sync.
    @discardableResult
    public mutating func succeeded(at date: Date) -> TimeInterval {
        syncing = false
        lastSuccess = date
        failure = nil
        failedAt = nil
        failuresInARow = 0
        return schedule(after: Self.interval, from: date)
    }

    /// Returns how long to wait before the next sync.
    @discardableResult
    public mutating func failed(_ failure: Failure, at date: Date) -> TimeInterval {
        syncing = false
        self.failure = failure
        failedAt = date
        failuresInARow += 1
        return schedule(after: retryDelay, from: date)
    }

    /// The sync was stopped before it finished; nothing is learned from it.
    public mutating func cancelled() {
        syncing = false
    }

    /// How long to wait after the latest failure: 30 s, 1, 2 and 4 min, then the normal interval.
    var retryDelay: TimeInterval {
        if failure == .refused { return Self.interval }
        let doubled = Self.firstRetry * pow(2, Double(max(0, failuresInARow - 1)))
        return min(doubled, Self.interval)
    }

    /// What the menu shows, if anything.
    public var problem: String? {
        switch failure {
        case nil: nil
        case .refused: "Usage Keeper refused the password."
        case let .other(message) where failuresInARow >= Self.warnAfter: "Usage Keeper: \(message)"
        case .other: nil
        }
    }

    private mutating func schedule(after delay: TimeInterval, from date: Date) -> TimeInterval {
        nextAttempt = date.addingTimeInterval(delay)
        return delay
    }
}
