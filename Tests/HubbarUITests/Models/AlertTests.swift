import AppKit
import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// Alerts: a budget that may run out before its reset, and a machine that stays busy, are each
/// told once, and again only after they clear.
@MainActor
struct AlertTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let claude = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .accounts(["b"])])

    func outlooks(_ chance: Double) -> [String: PoolOutlook] {
        [Pool.stepID(budget: "claude", index: 1): PoolOutlook(pool: "claude/2", runOutChance: chance, runsOutAt: nil, spareAtReset: [:])]
    }

    func budgetAlerts(_ budgets: [Config.Budget], _ outlooks: [String: PoolOutlook], held: Set<String> = []) -> [StudioAlert] {
        AlertWatch.current(budgets: budgets, outlooks: outlooks, sources: [], machines: [], now: now, held: held)
    }

    @Test func aBudgetThatRunsOutBeforeTheResetIsToldOnce() {
        // Likely to run out: on, and told.
        var held: Set<String> = []
        var (tell, next) = AlertWatch.fresh(budgetAlerts([claude], outlooks(0.7)), held: held)
        #expect(tell.map(\.id) == ["budget:claude"])
        #expect(tell.first?.title == "Claude may run out before the reset")
        #expect(tell.first?.detail == "70% likely, if the rest goes like usual days.")
        held = next

        // Still likely, or a little under the bar: still on, and not told again.
        for chance in [0.7, 0.45] {
            (tell, next) = AlertWatch.fresh(budgetAlerts([claude], outlooks(chance), held: held), held: held)
            #expect(tell.isEmpty && next == held)
        }
        // The forecast is not known for a moment: it stays on.
        #expect(budgetAlerts([claude], [:], held: held).first?.detail == "Still checking the forecast.")

        // Well under the bar: off. Coming back on tells again.
        (tell, held) = AlertWatch.fresh(budgetAlerts([claude], outlooks(0.3), held: held), held: held)
        #expect(tell.isEmpty && held.isEmpty)
        (tell, _) = AlertWatch.fresh(budgetAlerts([claude], outlooks(0.6), held: held), held: held)
        #expect(tell.count == 1)
    }

    @Test func aBudgetsOwnAlertDecides() {
        var off = claude
        off.alert = Config.Budget.Alert(enabled: false)
        #expect(budgetAlerts([off], outlooks(0.9)).isEmpty)

        var strict = claude
        strict.alert = Config.Budget.Alert(chance: 0.8)
        #expect(budgetAlerts([strict], outlooks(0.7)).isEmpty)
        #expect(budgetAlerts([strict], outlooks(0.85)).count == 1)

        // Never running out, or handing over to another budget, is no alert.
        #expect(budgetAlerts([claude], outlooks(0)).isEmpty)
        let handsOver = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"]), .budget("gemini")])
        #expect(budgetAlerts([handsOver], outlooks(0.9)).isEmpty)
        #expect(budgetAlerts([claude], [:]).isEmpty)
    }

    @Test func theStandardAlertIsSavedAsNone() throws {
        let strict = Config.Budget.Alert(chance: 0.8)
        var budgets = [claude].settingAlert(strict, in: "claude")
        #expect(budgets[0].alert == strict)
        #expect(budgets[0].shownAlert == strict)
        budgets = budgets.settingAlert(.standard, in: "claude")
        #expect(budgets[0].alert == nil)
        #expect(budgets[0].shownAlert == .standard)
        #expect([claude].settingAlert(strict, in: "other") == [claude])

        // Saved and read back; a file from before alerts reads as the standard alert.
        var saved = claude
        saved.alert = strict
        let read = try JSONDecoder().decode(Config.Budget.self, from: JSONEncoder().encode(saved))
        #expect(read == saved)
        let old = try JSONDecoder().decode(Config.Budget.self, from: Data(#"{"id":"c","name":"C","steps":[{"accounts":["a"]}]}"#.utf8))
        #expect(old.alert == nil && old.shownAlert.enabled)
    }

    func machine(_ cpu: [Double], memory: Double = 50) -> MachineState {
        let total: UInt64 = 100_000_000_000
        let history = cpu.enumerated().map { index, value in
            MachineSample(
                observedAt: now.addingTimeInterval(Double(index - cpu.count + 1) * 60),
                cpuPercent: value,
                memoryUsedBytes: UInt64(memory / 100 * Double(total)),
                memoryTotalBytes: total
            )
        }
        let snapshot = MachineSnapshot(hostname: "build-01", observedAt: now, cpuPercent: cpu.last ?? 0, memoryUsedBytes: 0, memoryTotalBytes: total)
        return MachineState(id: "build", name: "build-01", snapshot: snapshot, history: history)
    }

    @Test func aMachineAboveItsBarForTenMinutesIsTold() {
        let source = SourceConfig(id: "build", kind: .machine, name: "build-01", options: ["url": "http://build:9410", "alertCPU": "90", "alertMemory": "80"])
        func alerts(_ machine: MachineState?, held: Set<String> = []) -> [String] {
            AlertWatch.current(budgets: [], outlooks: [:], sources: [source], machines: machine.map { [$0] } ?? [], now: now, held: held).map(\.id)
        }
        let busy = Array(repeating: 95.0, count: 11)
        #expect(alerts(machine(busy)) == ["machine:build:cpu"])
        #expect(alerts(machine(busy, memory: 85)) == ["machine:build:cpu", "machine:build:memory"])
        // Only a few minutes busy, or one quiet minute in the ten: not yet.
        #expect(alerts(machine([95, 95, 95])).isEmpty)
        #expect(alerts(machine([95, 95, 95, 95, 95, 40, 95, 95, 95, 95, 95])).isEmpty)

        // On, it stays on a little under the bar, and while the machine is not known.
        let held: Set<String> = ["machine:build:cpu"]
        #expect(alerts(machine([95, 87]), held: held) == ["machine:build:cpu"])
        #expect(alerts(nil, held: held) == ["machine:build:cpu"])
        #expect(alerts(machine([95, 70]), held: held).isEmpty)

        let alert = AlertWatch.current(budgets: [], outlooks: [:], sources: [source], machines: [machine(busy)], now: now)[0]
        #expect(alert.title == "build-01 is busy")
        #expect(alert.detail == "CPU has stayed above 90% for 10 minutes.")
        #expect(alert.target == .source("build"))
    }

    @Test func aMachineAlertIsAPercent() {
        for (value, expected) in [("90", 90.0), ("100", 100), ("0", nil), ("150", nil), ("busy", nil)] as [(String, Double?)] {
            let source = SourceConfig(id: "m", kind: .machine, options: ["alertCPU": value, "alertMemory": value])
            #expect(source.alertCPU == expected && source.alertMemory == expected)
        }
        #expect(SourceConfig(id: "m", kind: .machine).alertCPU == nil)
    }

    /// The budget card's Alerts tab, the alert badge and the live bar's alert line draw.
    @Test func anAlertIsNamedOnTheCardAndInTheLiveBar() async throws {
        var content = Sample.small
        let budget = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["a"])])
        content.outlooks["claude"] = PoolOutlook(pool: "claude", runOutChance: 0.9, runsOutAt: nil, spareAtReset: [:])
        let wire = WirePort(drag: CanvasDragHandler(changed: { _, _ in }, ended: {}))
        let alerts = content.alerts(budgets: [budget])
        #expect(alerts.map(\.target) == [.pool("claude")])
        for (open, tab) in [(false, BudgetCanvasCard.Tab.stack), (true, .alerts)] {
            for alert in [nil, Config.Budget.Alert(enabled: false, chance: 0.65)] {
                var shown = budget
                shown.alert = alert
                let card = BudgetCanvasCard(budget: shown, budgets: [shown], content: content, open: open, portY: 40, onSelect: {}, edit: { _ in }, wire: wire, tab: tab)
                try await draw(card.coordinateSpace(name: "root"), 500, 600, says: open ? ["Alerts"] : ["Claude"])
            }
        }
        let more = alerts + [StudioAlert(id: "x", subject: .machine("m"), title: "Mac is busy", detail: "CPU")]
        for (shown, words) in [(alerts, []), (more, ["and 1 more"])] {
            try await draw(StudioLiveMenuBar(items: content.layout.items, content: content, selectedItemID: nil, alerts: shown, open: { _ in }), 1100, 48, says: ["Claude may run out before the reset"] + words)
        }
    }
}
