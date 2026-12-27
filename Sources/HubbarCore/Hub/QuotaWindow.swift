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

/// What a limit counts: all of an account's use, or only the use of one model or feature.
public enum LimitScope: Hashable, Sendable {
    case everything
    /// The model or feature, as its provider names it ("Opus").
    case only(String)

    var name: String? {
        if case let .only(name) = self { return name }
        return nil
    }
}

/// Which limit it is. An account has at most one of each kind, and only limits of one kind can be
/// averaged over accounts: a weekly limit on one model is not the weekly limit.
public struct LimitKind: Hashable, Sendable {
    public let length: WindowLength
    public let scope: LimitScope

    public init(_ length: WindowLength, scope: LimitScope = .everything) {
        self.length = length
        self.scope = scope
    }

    /// "5-hour", "Weekly", "Weekly Opus".
    public var label: String { [length.label, scope.name].compactMap(\.self).joined(separator: " ") }
    /// "5h", "7d", "7d Opus".
    public var shortLabel: String { [length.shortLabel, scope.name].compactMap(\.self).joined(separator: " ") }

    /// Shortest first; at one length the limit on everything, then the others by name.
    static func precedes(_ one: LimitKind, _ other: LimitKind) -> Bool {
        (one.length.seconds, one.scope.name ?? "") < (other.length.seconds, other.scope.name ?? "")
    }
}

/// One usage limit: of an account, as its provider reports it, or of a budget, averaged over its
/// accounts.
public struct QuotaWindow: Hashable, Sendable {
    public let length: WindowLength
    public let scope: LimitScope
    /// 0 to 100. Providers report whole percents.
    public let usedPercent: Double
    /// When the window resets. Nil when the window has not started (no request since the last reset).
    public let resetsAt: Date?

    public init(length: WindowLength, scope: LimitScope = .everything, usedPercent: Double, resetsAt: Date?) {
        self.length = length
        self.scope = scope
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    public var kind: LimitKind { LimitKind(length, scope: scope) }

    /// The limits of several accounts together, shortest first: each kind averaged over the accounts
    /// that have it, with the soonest reset.
    public static func averaged(_ accounts: [[QuotaWindow]]) -> [QuotaWindow] {
        Dictionary(grouping: accounts.joined(), by: \.kind).map { kind, group in
            QuotaWindow(
                length: kind.length, scope: kind.scope,
                usedPercent: group.reduce(0) { $0 + $1.usedPercent } / Double(group.count),
                resetsAt: group.compactMap(\.resetsAt).min()
            )
        }.sorted { LimitKind.precedes($0.kind, $1.kind) }
    }

    /// Nothing the limit covers is served until it resets.
    public var isFull: Bool { usedPercent >= 100 }

    /// Fraction of the window elapsed at `now` (0 at start, 1 at reset), or nil when idle.
    public func progress(at now: Date) -> Double? {
        guard let resetsAt else { return nil }
        return 1 - resetsAt.timeIntervalSince(now) / Double(length.seconds)
    }
}

/// Resets an account has saved up and can spend to clear its limits before they reset by themselves.
public struct SavedResets: Hashable, Sendable {
    public var count: Int
    /// When the first of them expires; nil when that is not known.
    public var soonestExpiry: Date?

    public init(count: Int, soonestExpiry: Date? = nil) {
        self.count = count
        self.soonestExpiry = soonestExpiry
    }

    /// Those of several accounts together; nil when there are none to spend.
    public static func adding(_ resets: [SavedResets]) -> SavedResets? {
        let count = resets.reduce(0) { $0 + $1.count }
        return count > 0 ? SavedResets(count: count, soonestExpiry: resets.compactMap(\.soonestExpiry).min()) : nil
    }
}

/// What an account can still spend after its limits, in the provider's own credits.
public struct SpareCredits: Hashable, Sendable {
    /// Nil when there is no end to them.
    public var balance: Double?

    public init(balance: Double?) { self.balance = balance }
}

/// Which limits a block is about, when an account or budget has several.
public enum WindowSelection: String, Codable, Hashable, Sendable, CaseIterable {
    /// The one that budgets the account: weekly if present, else the longest.
    case primary
    /// The same, as a person picks it.
    case weekly
    /// The 5-hour limit, and nothing when there is none.
    case short
    /// Whichever limit on everything is closest to running out.
    case tightest
    /// The weekly one, unless a shorter limit holds the account or budget back now.
    case automatic
    case all

    public var label: String {
        switch self {
        case .primary, .weekly: "Weekly"
        case .short: "5-hour"
        case .tightest: "Tightest"
        case .automatic: "Automatic"
        case .all: "All limits"
        }
    }

    /// The matching limits, shortest first. What holds an account or budget back takes more than
    /// its limits to tell (`LimitHold`), so `.automatic` is the weekly one here.
    public func resolve(from windows: [QuotaWindow]) -> [QuotaWindow] {
        switch self {
        case .primary, .weekly, .automatic: [mainWindow(windows)].compactMap(\.self)
        case .short: windows.filter { $0.kind == LimitKind(.fiveHours) }
        case .tightest: [tightestWindow(windows)].compactMap(\.self)
        case .all: windows.sorted { LimitKind.precedes($0.kind, $1.kind) }
        }
    }
}

/// The window that budgets an account: the weekly one, else the longest. A limit on one model
/// never does.
public func mainWindow(_ windows: [QuotaWindow]) -> QuotaWindow? {
    let general = windows.filter { $0.scope == .everything }
    return general.first { $0.length == .weekly } ?? general.max { $0.length.seconds < $1.length.seconds }
}

/// The limit on everything closest to running out; of two as full, the longer one, which lasts.
func tightestWindow(_ windows: [QuotaWindow]) -> QuotaWindow? {
    windows.filter { $0.scope == .everything }.max { ($0.usedPercent, $0.length.seconds) < ($1.usedPercent, $1.length.seconds) }
}

/// Whether a limit shorter than the weekly one is what counts now, so nothing looks fine while an
/// account is blocked or nearly so.
public enum LimitHold {
    /// How full a limit is before it counts as nearly used up.
    public static let nearlyFull = 80.0

    /// The short limit that holds these accounts back at `now`, each given by its limits: nearly or
    /// fully used on the account with the most room, since one account with room serves for all.
    /// Nil when there is room, or when the main limit is what runs out. An account without known
    /// limits says nothing.
    public static func holding(_ accounts: [[QuotaWindow]], at now: Date) -> QuotaWindow? {
        let tightest = accounts.compactMap { windows -> (limit: QuotaWindow, isMain: Bool)? in
            // One that reset since it was read is empty again.
            tightestWindow(windows.filter { $0.resetsAt.map { $0 > now } ?? true || $0 == mainWindow(windows) })
                .map { ($0, $0 == mainWindow(windows)) }
        }
        let roomiest = tightest.min {
            ($0.limit.usedPercent, $0.limit.resetsAt ?? .distantFuture) < ($1.limit.usedPercent, $1.limit.resetsAt ?? .distantFuture)
        }
        guard let roomiest, !roomiest.isMain, roomiest.limit.usedPercent >= nearlyFull else { return nil }
        return roomiest.limit
    }

    /// Until when a full short limit keeps an account from serving, though its main one has room.
    static func blockedUntil(_ windows: [QuotaWindow], now: Date) -> Date? {
        let main = mainWindow(windows)
        return windows.filter { $0.scope == .everything && $0 != main && $0.isFull }.compactMap(\.resetsAt).filter { $0 > now }.max()
    }
}
