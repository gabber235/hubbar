import Foundation
import SwiftUI
import Testing
@testable import HubbarCore
@testable import HubbarUI

/// What the stat blocks say in the menu bar, where each one is a single piece of text.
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
            stats: stats.map { ["p": $0] } ?? [:]
        )
    }

    func stats(perPercent: Double? = 2, usualUsed: Double? = 16) -> PoolStats {
        PoolStats(
            pool: "p", windowStart: now.addingTimeInterval(-3 * 86_400), spent: 412, spentToday: 8,
            models: [ModelSpend(model: "Opus", dollars: 309), ModelSpend(model: "Sonnet", dollars: 103)],
            pastDays: [], usualToday: 6, dollarsPerPercent: perPercent, usualUsed: usualUsed
        )
    }

    func say(_ kind: Block.Kind, _ width: Block.Width, _ content: MenuContent) -> Text? {
        MenuBarText.text(Block(kind: kind, width: width), content)
    }

    @Test func paceComparesUseWithUsualByNow() {
        #expect(say(.pace, .compact, content(stats: stats())) == Text(verbatim: "6% over"))
        #expect(say(.pace, .regular, content(stats: stats(usualUsed: 30))) == Text(verbatim: "8% under usual"))
        #expect(say(.pace, .compact, content(stats: stats(usualUsed: 21.6))) == Text(verbatim: "on pace"))
        #expect(say(.pace, .wide, content(stats: stats())) == Text(verbatim: "22% used, usually 16% by now"))
        #expect(say(.pace, .compact, content(stats: stats(perPercent: nil, usualUsed: nil))) == Text(verbatim: "…"))
    }

    @Test func perDaySpreadsTheRoomOverTheDaysLeft() {
        // 78% left over 4 days.
        #expect(say(.perDay, .compact, content()) == Text(verbatim: "20%/day"))
        #expect(say(.perDay, .regular, content()) == Text(verbatim: "20% a day"))
    }

    @Test func todayReadsAsAShareOnceAPercentIsKnown() {
        #expect(say(.today, .regular, content(stats: stats())) == Text(verbatim: "4%, usually 3%"))
        #expect(say(.today, .regular, content(stats: stats(perPercent: nil))) == Text(verbatim: "$8, usually $6"))
    }

    @Test func spendAndModelsUseListPriceDollars() {
        #expect(say(.spend, .wide, content(stats: stats())) == Text(verbatim: "$412 this window, $8 today"))
        #expect(say(.models, .regular, content(stats: stats())) == Text(verbatim: "Opus 75%, Sonnet 25%"))
    }

    @Test func chanceWaitsForTheOutlook() {
        let outlook = PoolOutlook(pool: "p", runOutChance: 0.17, runsOutAt: nil, spareAtReset: [a: 20])
        #expect(say(.chance, .compact, content(outlook: outlook)) == Text(verbatim: "17% out"))
        #expect(say(.chance, .regular, content()) == Text(verbatim: "learning"))
    }

    @Test func smallSharesKeepADecimal() {
        #expect(0.3.share == "0.3%")
        #expect(4.0.share == "4%")
        #expect(9.96.share == "10%")
        #expect(12.4.share == "12%")
    }

    @Test func pastDaysHasNoMenuBarText() {
        #expect(say(.pastDays, .regular, content(stats: stats())) == nil)
        #expect(!Surface.menuBar.kinds.contains(.pastDays))
    }

    @Test func standardLayoutUsesOnlyKindsEachSurfaceTakes() {
        for surface in Surface.allCases {
            #expect(Layout.standard[surface].allSatisfy { surface.kinds.contains($0.kind) })
        }
    }
}
