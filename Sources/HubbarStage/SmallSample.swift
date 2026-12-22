import Foundation
import HubbarCore
import HubbarSample
import HubbarUI

public extension Sample {
    /// A smaller setup for tests, with what the full sample has none of: an Antigravity budget the
    /// Claude one falls back on, a busy machine that can't be read, and credits that run low.
    static let small: MenuContent = {
        let now = Date(timeIntervalSince1970: 1_796_459_460) // Sat 5 Dec 2026 08:31 UTC
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "claude@example.com", status: .active, requestsServed: 100, recentRequests: [10], sourceID: "hub")
        let agy = Account(id: AccountID(rawValue: "antigravity:gemini-models"), provider: .antigravity, label: "Gemini Models", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")
        let pools = Pool.resolve(budgets: [
            Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .budget("agy")]),
            Config.Budget(id: "agy", name: "Gemini", steps: [.accounts(["antigravity:gemini-models"])]),
        ], accounts: [a, agy])

        let machine = MachineState(
            id: "mac-studio",
            name: "Mac Studio",
            snapshot: MachineSnapshot(
                hostname: "mac-studio",
                observedAt: now,
                uptimeSeconds: 86_400,
                cpuPercent: 72,
                cpuCores: 16,
                load1m: 4.5,
                memoryUsedBytes: 56_000_000_000,
                memoryTotalBytes: 68_719_476_736,
                topCPUProcesses: [
                    ProcessMetric(pid: 1, name: "swiftc", cpuPercent: 52, memoryBytes: 3_000_000_000, project: "hubbar", t3ThreadID: "t3-0f15ee4e"),
                ],
                t3Threads: [
                    ThreadResourceUsage(project: "hubbar", threadID: "t3-0f15ee4e", cpuPercent: 52, memoryBytes: 3_000_000_000, processCount: 2, topProcess: "swiftc"),
                ]
            ),
            history: [
                MachineSample(observedAt: now.addingTimeInterval(-600), cpuPercent: 40, memoryUsedBytes: 50_000_000_000, memoryTotalBytes: 68_719_476_736, load1m: 2.5),
                MachineSample(observedAt: now, cpuPercent: 72, memoryUsedBytes: 56_000_000_000, memoryTotalBytes: 68_719_476_736, load1m: 4.5),
            ]
        )

        let credit = CreditSnapshot(
            sourceID: "openrouter",
            provider: .openRouter,
            name: "OpenRouter",
            observedAt: now,
            remainingDollars: 42.5,
            totalPurchasedDollars: 100.0,
            spentTodayDollars: 5.0,
            spent30dDollars: 57.5,
            dailySpend: [
                CreditDaySpend(start: now.addingTimeInterval(-86_400), dollars: 6.0),
                CreditDaySpend(start: now, dollars: 5.0),
            ],
            breakdown: [
                CreditBreakdownItem(category: .model, label: "Claude Opus", dollars: 40.0),
                CreditBreakdownItem(category: .apiKey, label: "ci-key", dollars: 17.5),
            ],
            dailyBurnRate: 5.5,
            runwayDays: 7.7,
            runsOutAt: now.addingTimeInterval(7.7 * 86_400)
        )

        let sources: [SourceConfig] = [
            .cliProxy(id: "hub", name: "CLIProxy Hub", url: URL(string: "https://hub.example.net")!),
            .antigravity(id: "antigravity", name: "Antigravity"),
            SourceConfig(id: "mac-studio", kind: .machine, name: "Mac Studio", options: ["url": "http://localhost:9410"]),
            SourceConfig(id: "openrouter", kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"]),
        ]

        return MenuContent(
            connection: .live,
            accounts: [a, agy],
            busy: a.id,
            quotas: [
                a.id: [QuotaWindow(length: .weekly, usedPercent: 25, resetsAt: now.addingTimeInterval(4 * 86_400))],
                agy.id: [QuotaWindow(length: .weekly, usedPercent: 10, resetsAt: now.addingTimeInterval(5 * 86_400))],
            ],
            plans: [a.id: "Max 20x", agy.id: "Antigravity"],
            now: now,
            pools: pools,
            outlooks: ["claude": PoolOutlook(pool: "claude", runOutChance: 0.1, runsOutAt: nil, spareAtReset: [a.id: 35])],
            stats: ["agy": PoolStats(pool: "agy", windowStart: now.addingTimeInterval(-86_400), spent: 10, spentToday: 2, models: [], pastDays: [], dollarsPerPercent: 1.0, hasDollarSpend: false)],
            layout: .standard,
            sources: sources,
            sourceHealth: ["hub": .live(now), "antigravity": .connecting, "mac-studio": .failed("offline"), "openrouter": .idle],
            machines: [machine],
            credits: [credit],
            locale: Locale(identifier: "en_GB"),
            timeZone: TimeZone(identifier: "UTC")!
        )
    }()
}
