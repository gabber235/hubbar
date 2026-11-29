import Foundation
import SwiftUI
import Testing
@testable import HubbarCore
@testable import HubbarUI

/// What the stat blocks read: the number, its word, what it is measured against, and its tone.
@MainActor
struct StatBlockTests {
    let a = AccountID(rawValue: "a")
    let now = Date(timeIntervalSince1970: 1_795_854_660)

    /// One pool at 22% used that resets in four days, with a percent worth 2 dollars.
    func content(stats: PoolStats? = nil, outlook: PoolOutlook? = nil) -> MenuContent {
        let account = Account(id: a, provider: .claude, label: "a@example.com", status: .active, requestsServed: 0, recentRequests: [])
        return MenuContent(
            connection: .live, accounts: [account], busy: a,
            quotas: [a: [QuotaWindow(length: .weekly, usedPercent: 22, resetsAt: now.addingTimeInterval(4 * 86_400))]],
            now: now,
            pools: [Pool(id: "p", name: "P", accounts: [a])],
            outlooks: outlook.map { ["p": $0] } ?? [:],
            stats: stats.map { ["p": $0] } ?? [:],
            locale: Locale(identifier: "en_GB"),
            timeZone: TimeZone(identifier: "UTC")!
        )
    }

    func stats(perPercent: Double? = 2, usualUsed: Double? = 16) -> PoolStats {
        PoolStats(
            pool: "p", windowStart: now.addingTimeInterval(-3 * 86_400), spent: 412, spentToday: 8,
            models: [ModelSpend(model: "Opus", dollars: 309), ModelSpend(model: "Sonnet", dollars: 103)],
            pastDays: [], usualToday: 6, dollarsPerPercent: perPercent, usualUsed: usualUsed
        )
    }

    func read(_ kind: Block.Kind, _ content: MenuContent) -> Reading? {
        BlockView.reading(Block(kind: kind), content)
    }

    @Test func paceComparesUseWithUsualByNow() {
        #expect(read(.pace, content(stats: stats()))?.value == "+6%")
        #expect(read(.pace, content(stats: stats()))?.caption == "22% used, usual 16%")
        #expect(read(.pace, content(stats: stats(usualUsed: 30)))?.value == "−8%")
        #expect(read(.pace, content(stats: stats(usualUsed: 21.6)))?.value == "on pace")
        #expect(read(.pace, content(stats: stats(usualUsed: 10)))?.tone == .tight)
        #expect(read(.pace, content(stats: stats(perPercent: nil, usualUsed: nil)))?.value == "learning")
    }

    @Test func perDaySpreadsTheRoomOverTheDaysLeft() {
        // 78% left over four days.
        let reading = read(.perDay, content())
        #expect(reading?.value == "20%")
        #expect(reading?.unit == "a day")
        #expect(reading?.barUnit == "/d")
    }

    @Test func todayReadsAsAShareOnceAPercentIsKnown() {
        #expect(read(.today, content(stats: stats()))?.value == "4%")
        #expect(read(.today, content(stats: stats()))?.caption == "usual by now 3%")
        #expect(read(.today, content(stats: stats(perPercent: nil)))?.value == "$8")
    }

    @Test func spendAndModelsUseListPriceDollars() {
        #expect(read(.spend, content(stats: stats()))?.value == "$412")
        let models = read(.models, content(stats: stats()))
        #expect(models?.value == "Opus")
        #expect(models?.unit == "75%")
        #expect(models?.caption == "then Sonnet 25%")
    }

    @Test func chanceWaitsForTheOutlook() {
        let outlook = PoolOutlook(pool: "p", runOutChance: 0.17, runsOutAt: nil, spareAtReset: [a: 20])
        #expect(read(.chance, content(outlook: outlook))?.value == "17%")
        #expect(read(.chance, content())?.value == "learning")
        #expect(read(.chance, content())?.tone == .quiet)
    }

    @Test func outlookSaysWhenItRunsOutByTheClock() {
        let spare = PoolOutlook(pool: "p", runOutChance: 0.25, runsOutAt: nil, spareAtReset: [a: 20])
        #expect(read(.outlook, content(outlook: spare))?.value == "20%")
        #expect(read(.outlook, content(outlook: spare))?.tone == .tight)
        let out = PoolOutlook(pool: "p", runOutChance: 0.9, runsOutAt: now.addingTimeInterval(2 * 86_400 + 5_400), spareAtReset: [a: 0])
        #expect(read(.outlook, content(outlook: out))?.value == "Mon")
        #expect(read(.outlook, content(outlook: out))?.caption == "Runs out Mon 10:01")
        #expect(read(.outlook, content(outlook: out))?.tone == .out)
    }

    @Test func resetReadsInTheLocalesClock() {
        // Four days out: the day, with the time and distance below.
        #expect(read(.reset, content())?.value == "Wed")
        #expect(read(.reset, content())?.caption == "Wed 08:31, in 4 days")
    }

    @Test func smallSharesKeepADecimal() {
        #expect(0.3.share == "0.3%")
        #expect(4.0.share == "4%")
        #expect(9.96.share == "10%")
        #expect(12.4.share == "12%")
    }

    @Test func listsOfEveryPoolStayOutOfTheMenuBar() {
        #expect(!Surface.menuBar.kinds.contains(.pools))
        #expect(!Surface.menuBar.kinds.contains(.accounts))
    }

    @Test func standardLayoutUsesOnlyKindsEachSurfaceTakes() {
        for surface in Surface.allCases {
            #expect(Layout.standard[surface].allSatisfy { surface.kinds.contains($0.kind) })
        }
    }

    @Test func rowsPairRegularBlocksAndKeepWideOnesAlone() {
        let blocks = [
            Block(id: "w", kind: .outlook, width: .wide),
            Block(id: "r1", kind: .pace), Block(id: "r2", kind: .perDay), Block(id: "r3", kind: .today),
            Block(id: "c1", kind: .spend, width: .compact), Block(id: "c2", kind: .reset, width: .compact),
            Block(id: "c3", kind: .chance, width: .compact), Block(id: "c4", kind: .models, width: .compact),
            Block(id: "p", kind: .pools, width: .regular), Block(id: "r4", kind: .spend),
        ]
        #expect(BlockStack.rows(blocks).map { $0.map(\.id) } == [["w"], ["r1", "r2"], ["r3"], ["c1", "c2", "c3"], ["c4"], ["p"], ["r4"]])
    }
}
