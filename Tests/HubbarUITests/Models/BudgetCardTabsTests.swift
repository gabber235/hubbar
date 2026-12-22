import AppKit
import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// The budget card's Forecast and Notes tabs: the note saved with the budget, and each step's
/// outlook in plain words.
@MainActor
struct BudgetCardTabsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aNoteSavesWithTheBudgetAndOlderBudgetsStillLoad() throws {
        let old = try JSONDecoder().decode(Config.Budget.self, from: Data(#"{"id":"claude","name":"Claude","steps":[{"accounts":["a"]}]}"#.utf8))
        #expect(old.note == nil)

        let budgets = [old].settingNote("Shared with the team", in: "claude")
        #expect(budgets[0].note == "Shared with the team")
        let saved = try JSONDecoder().decode(Config.Budget.self, from: JSONEncoder().encode(budgets[0]))
        #expect(saved.note == "Shared with the team")

        #expect(budgets.settingNote("  \n", in: "claude")[0].note == nil)
        #expect(budgets.settingNote("Other", in: "codex") == budgets)
    }

    @Test func theForecastSaysEachStepsOutlook() {
        var content = Sample.small
        let budget = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .accounts(["b"]), .credits("openrouter"), .budget("agy")])
        content.outlooks = [
            "claude": PoolOutlook(pool: "claude", runOutChance: 0.8, runsOutAt: now.addingTimeInterval(3_600), spareAtReset: [AccountID(rawValue: "a"): 12]),
            Pool.stepID(budget: "claude", index: 2): PoolOutlook(pool: "claude/3", runOutChance: 0.1, runsOutAt: nil, spareAtReset: [:]),
        ]
        let rows = content.outlookRows(for: budget, budgets: [budget], forecast: content.budgetForecast(budgets: [budget]))
        #expect(rows.map(\.index) == [0, 1, 2])
        #expect(rows[0].chance == "80% chance to run out" && rows[0].warn)
        #expect(rows[0].lines.first?.hasPrefix("Runs out ") == true)
        #expect(rows[0].lines.last?.hasSuffix(" 12%") == true)
        #expect(rows[1] == BudgetOutlookRow(index: 1, title: "b", chance: "learning", lines: [], warn: false))
        #expect(rows[2].chance == "10% chance to run out" && !rows[2].warn)
        #expect(content.outlookRows(for: Config.Budget(id: "x", name: "X", steps: [.accounts([])]), budgets: [], forecast: content.budgetForecast(budgets: []))[0].title == "No accounts yet")
    }

    @Test func everyTabShowsItsOwnPart() async throws {
        var content = Sample.small
        content.outlooks["claude"] = PoolOutlook(pool: "claude", runOutChance: 0.9, runsOutAt: now, spareAtReset: [:])
        let budget = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"])], note: "Shared")
        let wire = WirePort(space: "root", changed: { _ in }, ended: { _ in }, hoverVerdict: nil)
        for (tab, words) in [(BudgetCanvasCard.Tab.stack, "Add to the stack"), (.forecast, "90% chance to run out"), (.alerts, "Alert"), (.notes, "Shared")] {
            let card = BudgetCanvasCard(budget: budget, budgets: [budget], content: content, open: true, portY: 40, onSelect: {}, edit: { _ in }, wire: wire, tab: tab)
            try await draw(card.coordinateSpace(name: "root"), 500, 600, says: [words])
        }
    }
}
