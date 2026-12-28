import Foundation
import HubbarCore

/// Fixed sample data on a pinned clock, time zone and locale. The look tool draws from it, and the app
/// shows it when launched with `--look`, so a recording of the real window holds no one's accounts.
public enum Sample {
    public static let utc = TimeZone(identifier: "UTC")!
    // English words with a 24 hour clock, so the stills show times the way most of the world reads them.
    public static let locale = Locale(identifier: "en_GB")
    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        calendar.locale = locale
        return calendar
    }()
    public static let now = Date(timeIntervalSince1970: 1_795_854_660) // Sat 28 Nov 2026 08:31 UTC

    // Two Claude accounts and two Codex accounts, the way a hub with fill-first routing looks: one
    // busy, one waiting out a cooldown, one never used.
    public static let accounts = [
        Account(id: AccountID(rawValue: "b"), provider: .claude, label: "claude-b@example.com", status: .active, requestsServed: 1_429, recentRequests: [0, 78, 143, 18], sourceID: "hub"),
        Account(id: AccountID(rawValue: "a"), provider: .claude, label: "claude-a@example.com", status: .unavailable(until: now.addingTimeInterval(5_400)), requestsServed: 462, recentRequests: [12, 0, 0, 0], sourceID: "hub"),
        Account(id: AccountID(rawValue: "c"), provider: .codex, label: "codex-c@example.com", status: .active, requestsServed: 2, recentRequests: [0, 0, 0, 0], sourceID: "hub"),
        Account(id: AccountID(rawValue: "d"), provider: .codex, label: "codex-d@example.com", status: .active, requestsServed: 0, recentRequests: [], sourceID: "hub"),
    ]
    // Claude accounts pooled with an overflow; Codex accounts in pools of their own, one still learning.
    public static let budgets = [
        Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .budget("claude-spare")]),
        Config.Budget(id: "claude-spare", name: "Claude spare", steps: [.accounts(["a"])]),
    ]
    public static let pools = Pool.resolve(budgets: budgets, accounts: accounts)
    public static let today = calendar.startOfDay(for: now)
}
