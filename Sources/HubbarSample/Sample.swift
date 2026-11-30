import Foundation
import HubbarCore
import HubbarUI

/// Fixed sample data: four accounts in three pools on a pinned clock, time zone and locale. The
/// look tool draws its stills and films from it, and the app shows it when launched with
/// `--look`, so a recording of the real window holds no one's accounts.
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
        Account(id: AccountID(rawValue: "b"), provider: .claude, label: "claude-b@example.com", status: .active, requestsServed: 1_429, recentRequests: [0, 78, 143, 18]),
        Account(id: AccountID(rawValue: "a"), provider: .claude, label: "claude-a@example.com", status: .unavailable(until: now.addingTimeInterval(5_400)), requestsServed: 462, recentRequests: [12, 0, 0, 0]),
        Account(id: AccountID(rawValue: "c"), provider: .codex, label: "codex-c@example.com", status: .active, requestsServed: 2, recentRequests: [0, 0, 0, 0]),
        Account(id: AccountID(rawValue: "d"), provider: .codex, label: "codex-d@example.com", status: .active, requestsServed: 0, recentRequests: []),
    ]
    public static let plans: [AccountID: String] = [AccountID(rawValue: "b"): "Max 20x", AccountID(rawValue: "a"): "Max 5x", AccountID(rawValue: "c"): "Plus"]
    public static let quotas: [AccountID: [QuotaWindow]] = [
        AccountID(rawValue: "b"): [QuotaWindow(length: .weekly, usedPercent: 4, resetsAt: now.addingTimeInterval(6 * 86_400 - 12_660))],
        AccountID(rawValue: "a"): [
            QuotaWindow(length: .fiveHours, usedPercent: 100, resetsAt: now.addingTimeInterval(5_400)),
            QuotaWindow(length: .weekly, usedPercent: 71, resetsAt: now.addingTimeInterval(4 * 86_400 + 30_540)),
        ],
        AccountID(rawValue: "c"): [QuotaWindow(length: .seconds(2_592_000), usedPercent: 4, resetsAt: now.addingTimeInterval(27 * 86_400))],
        AccountID(rawValue: "d"): [QuotaWindow(length: .seconds(2_592_000), usedPercent: 0, resetsAt: nil)],
    ]
    // Claude accounts pooled with an overflow; Codex accounts in pools of their own, one still learning.
    public static let pools = Pool.resolve([
        Config.Pool(id: "claude", name: "Claude", accounts: ["b"], overflow: "claude-spare"),
        Config.Pool(id: "claude-spare", name: "Claude spare", accounts: ["a"]),
    ], accounts: accounts)
    public static let today = calendar.startOfDay(for: now)
    public static let week = [9.0, 14, 13, 4, 3, 12].enumerated().map { DayOutlook(start: today.addingTimeInterval(Double($0.offset) * 86_400), usualPercent: $0.element) }
    public static let outlooks = [
        "claude": PoolOutlook(pool: "claude", runOutChance: 0.1, runsOutAt: nil, spareAtReset: [AccountID(rawValue: "b"): 38], days: week, usedToday: 3),
        "claude-spare": PoolOutlook(pool: "claude-spare", runOutChance: 0.8, runsOutAt: now.addingTimeInterval(3 * 86_400 + 5_400), spareAtReset: [AccountID(rawValue: "a"): 0]),
        "c": PoolOutlook(pool: "c", runOutChance: 0, runsOutAt: nil, spareAtReset: [AccountID(rawValue: "c"): 91]),
    ]
    // Two weeks of use: busy weekdays, quiet weekends, today partway.
    public static let fortnight = [31.0, 44, 52, 38, 47, 12, 6, 41, 58, 49, 55, 61, 9, 8].enumerated().map {
        DaySpend(start: today.addingTimeInterval(Double($0.offset - 13) * 86_400), dollars: $0.element)
    }
    // A usual weekday: quiet nights, a morning start, a busy afternoon.
    public static let usualDay = [0, 0, 0, 0, 0, 0, 0.5, 2, 3.5, 4, 4.5, 4, 2.5, 4, 5, 5, 4.5, 3.5, 2, 1, 1.5, 1, 0.5, 0.0]
    public static let stats = [
        "claude": PoolStats(
            pool: "claude", windowStart: now.addingTimeInterval(-86_400 - 12_660), spent: 102, spentToday: 8,
            models: [ModelSpend(model: "Opus", dollars: 74), ModelSpend(model: "Sonnet", dollars: 22), ModelSpend(model: "Haiku", dollars: 6)],
            pastDays: fortnight, usualToday: 6, todayHours: [0, 0, 0, 0, 0, 0, 0, 1.5, 6.5], usualHours: usualDay,
            dollarsPerPercent: 25.6, usualUsed: 2.5
        ),
        "claude-spare": PoolStats(
            pool: "claude-spare", windowStart: now.addingTimeInterval(-2 * 86_400 - 55_860), spent: 1_820, spentToday: 140,
            models: [ModelSpend(model: "Opus", dollars: 1_820)], pastDays: fortnight.map { DaySpend(start: $0.start, dollars: $0.dollars * 6) },
            usualToday: 60, todayHours: [0, 0, 0, 0, 0, 0, 12, 48, 80], usualHours: usualDay.map { $0 * 6 },
            dollarsPerPercent: 25.6, usualUsed: 52
        ),
        // Still learning what a percent is worth, so it reads in dollars.
        "c": PoolStats(
            pool: "c", windowStart: now.addingTimeInterval(-3 * 86_400), spent: 12, spentToday: 1,
            models: [ModelSpend(model: "gpt-5.3-codex", dollars: 12)], pastDays: fortnight.map { DaySpend(start: $0.start, dollars: $0.dollars / 10) },
            usualToday: 2, todayHours: [0, 0, 0, 0, 0, 0, 0, 0.4, 0.6], usualHours: usualDay.map { $0 / 10 }
        ),
    ]
    public static let live = MenuContent(connection: .live, accounts: accounts, busy: AccountID(rawValue: "b"), quotas: quotas, plans: plans, now: now, pools: pools, outlooks: outlooks, stats: stats, locale: locale, timeZone: utc)
    public static let unconfigured = MenuContent(connection: .notConfigured, accounts: [], busy: nil, quotas: [:], now: now, locale: locale, timeZone: utc)

    /// The busy Claude pool partway through more use: used, spare at the reset, the chance it runs
    /// out, and the hours used since the sample's last one. A refresh in the app moves the same way.
    public static func later(used: Double, spare: Double, chance: Double, runsOut: Date? = nil, hours: [Double]) -> MenuContent {
        let busy = AccountID(rawValue: "b")
        let more = hours.reduce(0, +)
        var content = live
        content.quotas[busy] = [QuotaWindow(length: .weekly, usedPercent: used, resetsAt: now.addingTimeInterval(6 * 86_400 - 12_660))]
        content.outlooks["claude"]?.spareAtReset = [busy: spare]
        content.outlooks["claude"]?.runOutChance = chance
        content.outlooks["claude"]?.runsOutAt = runsOut
        content.outlooks["claude"]?.usedToday = 3 + more / 25.6
        content.stats["claude"]?.todayHours += hours
        content.stats["claude"]?.spentToday += more
        content.stats["claude"]?.spent += more
        if var days = content.stats["claude"]?.pastDays, let last = days.indices.last {
            days[last].dollars += more
            content.stats["claude"]?.pastDays = days
        }
        return content
    }
}
