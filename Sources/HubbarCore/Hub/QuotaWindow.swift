import Foundation

/// How long a quota window lasts before it resets.
public enum WindowLength: Hashable, Sendable {
    case fiveHours
    case weekly
    case other(seconds: Int)

    /// Names the common lengths, so a 604,800 second window from any provider is `.weekly`.
    public static func seconds(_ seconds: Int) -> WindowLength {
        switch seconds {
        case 18_000: .fiveHours
        case 604_800: .weekly
        default: .other(seconds: seconds)
        }
    }

    public var seconds: Int {
        switch self {
        case .fiveHours: 18_000
        case .weekly: 604_800
        case let .other(seconds): seconds
        }
    }

    public var duration: Duration { .seconds(seconds) }

    /// Human-readable label for a quota limit window ("5-hour", "Weekly", "Monthly", "24h").
    public var label: String {
        switch self {
        case .fiveHours: "5-hour"
        case .weekly: "Weekly"
        case let .other(seconds):
            if seconds >= 28 * 86_400, seconds <= 31 * 86_400 {
                "Monthly"
            } else if seconds == 86_400 {
                "Daily"
            } else if seconds >= 86_400, seconds % 86_400 == 0 {
                "\(seconds / 86_400)-day"
            } else if seconds >= 3600, seconds % 3600 == 0 {
                "\(seconds / 3600)-hour"
            } else {
                "\(max(1, seconds / 60))m"
            }
        }
    }

    /// Compact label for tight rows and menu bar items ("5h", "7d", "30d").
    public var shortLabel: String {
        switch self {
        case .fiveHours: "5h"
        case .weekly: "7d"
        case let .other(seconds):
            if seconds >= 86_400, seconds % 86_400 == 0 {
                "\(seconds / 86_400)d"
            } else if seconds >= 3600, seconds % 3600 == 0 {
                "\(seconds / 3600)h"
            } else {
                "\(max(1, seconds / 60))m"
            }
        }
    }
}

/// One rate limit window of an account, as the provider reports it.
public struct QuotaWindow: Hashable, Sendable {
    public let length: WindowLength
    /// 0 to 100. Providers report whole percents.
    public let usedPercent: Double
    /// When the window resets. Nil when the window has not started (no request since the last reset).
    public let resetsAt: Date?

    public init(length: WindowLength, usedPercent: Double, resetsAt: Date?) {
        self.length = length
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }
}

/// Aggregated state for one quota limit window length across all accounts in a pool.
public struct PoolWindow: Hashable, Sendable, Identifiable {
    public let length: WindowLength
    /// Average used percent across pool members reporting this window length (0...100).
    public let usedPercent: Double
    /// Earliest known reset moment across members reporting this window length.
    public let resetsAt: Date?

    public var id: Int { length.seconds }

    public init(length: WindowLength, usedPercent: Double, resetsAt: Date?) {
        self.length = length
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    /// Fraction of the window elapsed at `now` (0 at start, 1 at reset), or nil when idle.
    public func progress(at now: Date) -> Double? {
        guard let resetsAt else { return nil }
        return 1 - resetsAt.timeIntervalSince(now) / Double(length.seconds)
    }
}

/// Which quota limit window(s) a block targets when an account or pool has multiple limits
/// (for example, both a 5-hour burst window and a 7-day weekly window).
public enum WindowSelection: String, Codable, Hashable, Sendable, CaseIterable {
    /// The primary budgeting limit (weekly if present, else longest).
    case primary
    /// Weekly / 7-day limit (or longest limit if no exact 7-day window exists).
    case weekly
    /// Short-term 5-hour limit (or shortest limit if no exact 5-hour window exists).
    case short
    /// Whichever limit is currently closest to running out (highest used percent).
    case tightest
    /// Every limit window reported by the account or pool.
    case all

    public var label: String {
        switch self {
        case .primary, .weekly: "Weekly"
        case .short: "5-hour"
        case .tightest: "Tightest"
        case .all: "All limits"
        }
    }

    /// Resolves the matching `QuotaWindow` values from an account's windows, shortest first.
    public func resolve(from windows: [QuotaWindow]) -> [QuotaWindow] {
        let sorted = windows.sorted { $0.length.seconds < $1.length.seconds }
        guard !sorted.isEmpty else { return [] }
        switch self {
        case .primary, .weekly:
            return mainWindow(sorted).map { [$0] } ?? []
        case .short:
            if let exact = sorted.first(where: { $0.length == .fiveHours }) { return [exact] }
            return sorted.first.map { [$0] } ?? []
        case .tightest:
            if let maxUsed = sorted.max(by: { lhs, rhs in
                if lhs.usedPercent != rhs.usedPercent { return lhs.usedPercent < rhs.usedPercent }
                return lhs.length.seconds < rhs.length.seconds
            }) {
                return [maxUsed]
            }
            return []
        case .all:
            return sorted
        }
    }

    /// Resolves the matching `PoolWindow` values from a pool's windows, shortest first.
    public func resolve(from windows: [PoolWindow]) -> [PoolWindow] {
        let sorted = windows.sorted { $0.length.seconds < $1.length.seconds }
        guard !sorted.isEmpty else { return [] }
        switch self {
        case .primary, .weekly:
            if let weekly = sorted.first(where: { $0.length == .weekly }) { return [weekly] }
            return sorted.last.map { [$0] } ?? []
        case .short:
            if let exact = sorted.first(where: { $0.length == .fiveHours }) { return [exact] }
            return sorted.first.map { [$0] } ?? []
        case .tightest:
            if let maxUsed = sorted.max(by: { lhs, rhs in
                if lhs.usedPercent != rhs.usedPercent { return lhs.usedPercent < rhs.usedPercent }
                return lhs.length.seconds < rhs.length.seconds
            }) {
                return [maxUsed]
            }
            return []
        case .all:
            return sorted
        }
    }
}

/// The window that budgets an account: the weekly one, else the longest.
public func mainWindow(_ windows: [QuotaWindow]) -> QuotaWindow? {
    windows.first { $0.length == .weekly } ?? windows.max { $0.length.seconds < $1.length.seconds }
}
