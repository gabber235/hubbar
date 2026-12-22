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

    /// The syncs that failed since the last one that worked.
    public struct Streak: Equatable, Sendable {
        /// What went wrong the latest time.
        public var failure: Failure
        public var count: Int
        public var lastAt: Date
    }

    public enum Phase: Equatable, Sendable {
        /// No sync is running or scheduled yet.
        case pending
        case syncing
        case waiting(until: Date)
    }

    public private(set) var phase = Phase.pending
    public private(set) var lastSuccess: Date?
    /// Nil once a sync works.
    public private(set) var streak: Streak?

    /// How often a healthy sync runs.
    public static let interval: TimeInterval = 300
    public static let firstRetry: TimeInterval = 30
    /// How many syncs in a row must fail before the menu warns.
    public static let warnAfter = 2

    public init() {}

    public var syncing: Bool { phase == .syncing }

    /// Whether the failures so far are worth showing in the menu.
    public var warns: Bool {
        guard let streak else { return false }
        return streak.failure == .refused || streak.count >= Self.warnAfter
    }

    public mutating func began() {
        phase = .syncing
    }

    /// Returns how long to wait before the next sync.
    @discardableResult
    public mutating func succeeded(at date: Date) -> TimeInterval {
        lastSuccess = date
        streak = nil
        return wait(Self.interval, from: date)
    }

    /// Returns how long to wait before the next sync.
    @discardableResult
    public mutating func failed(_ failure: Failure, at date: Date) -> TimeInterval {
        let count = (streak?.count ?? 0) + 1
        streak = Streak(failure: failure, count: count, lastAt: date)
        return wait(Self.retryDelay(after: failure, count: count), from: date)
    }

    /// The sync was stopped before it finished; nothing is learned from it.
    public mutating func cancelled() {
        phase = .pending
    }

    /// How long to wait after `count` failures in a row: 30 s, 1, 2 and 4 min, then the normal
    /// interval.
    static func retryDelay(after failure: Failure, count: Int) -> TimeInterval {
        if failure == .refused { return interval }
        return min(firstRetry * pow(2, Double(max(0, count - 1))), interval)
    }

    private mutating func wait(_ delay: TimeInterval, from date: Date) -> TimeInterval {
        phase = .waiting(until: date.addingTimeInterval(delay))
        return delay
    }
}

extension SyncStatus.Failure {
    /// The failure in a sentence, as the settings show it.
    public var message: String {
        switch self {
        case .refused: "Usage Keeper refused the password."
        case let .other(message): message
        }
    }
}

extension SyncStatus {
    /// What the menu shows, once the failures are worth showing.
    public var problem: String? {
        guard warns, let failure = streak?.failure else { return nil }
        return failure == .refused ? failure.message : "Usage Keeper: \(failure.message)"
    }
}
