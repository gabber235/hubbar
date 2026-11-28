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

/// The window that budgets an account: the weekly one, else the longest.
public func mainWindow(_ windows: [QuotaWindow]) -> QuotaWindow? {
    windows.first { $0.length == .weekly } ?? windows.max { $0.length.seconds < $1.length.seconds }
}
