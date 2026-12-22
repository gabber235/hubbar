import Foundation
@testable import HubbarCore
import HubbarSample
@testable import HubbarUI
import SwiftUI
import Testing

/// What the rows of a list share, whom a block is about, and what tells several of a kind apart.
@MainActor
struct ListTests {
    let a = AccountID(rawValue: "a"), b = AccountID(rawValue: "b"), c = AccountID(rawValue: "c")

    /// The sample with Claude's two accounts in one budget.
    var shared: MenuContent {
        var content = Sample.fiveHoursFull
        content.savedResets[a] = SavedResets(count: 1)
        content.pools = Pool.resolve(budgets: [Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"])])], accounts: Sample.accounts)
        return content
    }

    func rows(_ content: MenuContent, _ topic: Block.Topic = .budget) -> [RowContent] {
        let block = Block(each: topic)
        return content.entities(block.subject).map { RowContent(entity: $0, block: block, content: content) }
    }

    var machines: MenuContent {
        var content = Sample.live
        content.machines.append(MachineState(id: "mini", name: "Mac Mini", snapshot: Sample.machines[0].snapshot))
        return content
    }

    // MARK: Limits

    @Test func aBudgetListsEveryLimitOfEveryAccountInAllItsSteps() {
        let limits = rows(shared)[0].limits.flatMap(\.readings)
        #expect(limits.map(\.account) == [b, b, b, a, a])
        #expect(limits.map { $0.window?.label } == ["5-hour", "Weekly", "Weekly Opus", "5-hour", "Weekly"])
        #expect(limits.map(\.value) == ["100%", "41%", "63%", "100%", "71%"])
        #expect(limits.allSatisfy { $0.resets != nil })
    }

    @Test func allRowsShareTheirColumns() {
        let columns = ListColumns(rows(shared))
        #expect(columns.limitNames == ["5-hour", "Weekly", "Weekly Opus", "Monthly"])
        // Room for a full limit in every list, so a number that grows moves nothing.
        #expect(ListColumns(rows(Sample.live)).limitValues.contains("100%"))
        let widths = ["4%", "71%", "100%"].map { size(of: ColumnText(all: columns.limitValues) { Text(verbatim: "4%") }.id($0), offered: CGSize(width: 300, height: 20)).width }
        #expect(Set(widths).count == 1)
    }

    @Test func aListThatCountsDownSaysSo() {
        var content = Sample.live
        content.layout.menu = []
        let block = Block(shows: [.init(.used, ["count": "down"])], subject: .each(.budget))
        let row = RowContent(entity: content.pools[0], block: block, content: content)
        #expect(row.limits.flatMap(\.readings).map(ListColumns.amount) == ["96% left"])
    }

    @Test func aBarWithATickIsAsThickAsOneWithout() {
        let offered = CGSize(width: 100, height: 40)
        #expect(size(of: Meter(value: 0.5).fixedSize(horizontal: false, vertical: true), offered: offered).height == Scale.bar)
        #expect(size(of: Meter(value: 0.5, tick: 0.3).fixedSize(horizontal: false, vertical: true), offered: offered).height == Scale.bar)
    }

    @Test func todaysLineStopsNow() {
        let line = DayCurve.running([1, 2, 3], until: 2.5)
        #expect(line.map(\.hour) == [0, 1, 2, 2.5])
        #expect(line.last?.total == 6)
    }

    @Test func aFullShortLimitDoesNotColorHowTheWindowEnds() throws {
        let content = Sample.fiveHoursFull
        let use = Block(.outlook, width: .wide, options: ["look": "timeline"]).uses(on: .menu)[0]
        let reading = try #require(use.readings(of: content.pools[0], content).first)
        #expect(reading.tone == .out)
        guard case let .timeline(_, out, color, today, labels) = reading.graph[.timeline] else { return #expect(Bool(false), "no timeline") }
        #expect(out == nil && labels?.outcome == "38% spare")
        #expect(color == Reading.Tone.plain.fill && today == Reading.Tone.out.fill)
    }

    // MARK: Whom it is about

    @Test func rowsAboutOneMachineStandUnderItsNameOnce() {
        let blocks = [
            Block(id: "cpu", .cpu, about: .machine("mini")), Block(id: "memory", .memory, about: .machine("mini")),
            Block(id: "disk", .disk, about: .machine("mini"), width: .wide), Block(id: "other", .cpu, about: .machine("mac-studio"), width: .wide),
        ]
        let sections = BlockStack.sections(BlockStack.rows(blocks), machines)
        #expect(sections.map(\.heading) == ["Mac Mini", "Mac Studio"])
        #expect(sections.map(\.rows.count) == [2, 1])
    }

    @Test func aRowAboutTwoMachinesNamesThemInTheirTitles() {
        let blocks = [Block(id: "one", .cpu, about: .machine("mini")), Block(id: "two", .cpu, about: .machine("mac-studio"))]
        let sections = BlockStack.sections(BlockStack.rows(blocks), machines)
        #expect(sections.map(\.heading) == [nil])
        #expect(sections.map(\.key) == [nil])
    }

    @Test func aNameIsNotSaidAgain() {
        let named = [Block(id: "name", .name, about: .machine("mini"), width: .wide), Block(id: "cpu", .cpu, about: .machine("mini"), width: .wide)]
        #expect(BlockStack.sections(BlockStack.rows(named), machines).map(\.heading) == [nil])
        // Nor under a list that holds only this one.
        let listed = [Block(each: .machine), Block(id: "cpu", .cpu, about: .machine("mac-studio"), width: .wide)]
        #expect(BlockStack.sections(BlockStack.rows(listed), Sample.live).map(\.heading) == [nil, nil])
        #expect(BlockStack.sections(BlockStack.rows(listed), machines).map(\.heading) == [nil, "Mac Studio"])
    }

    // MARK: The menu bar

    func tags(_ blocks: [Block], _ content: MenuContent) -> [[String: String]] { MenuBarStrip.parts(blocks, content).map(\.tags) }

    @Test func aStripAboutTwoMachinesNamesEachOnce() {
        let blocks = ["mac-studio", "mini"].flatMap { [Block(id: "\($0)-cpu", .cpu, about: .machine($0)), Block(id: "\($0)-memory", .memory, about: .machine($0))] }
        #expect(tags(blocks, machines) == [["mac-studio": "MS"], [:], ["mini": "MM"], [:]])
        #expect(tags(Array(blocks.prefix(2)), machines) == [[:], [:]])
        let named = [Block(id: "name", .name, about: .machine("mini")), blocks[2], blocks[0]]
        #expect(tags(named, machines) == [[:], [:], ["mac-studio": "MS"]])
    }

    @Test func everyBudgetInTheMenuBarLeavesOutItsAccountsProviderAndPlan() {
        let summary = MenuBarStrip.summary(blocks: [Block(each: .budget)], content: Sample.live)
        #expect(summary.contains("Claude 38% spare"))
        #expect(!summary.contains("Max 20x"))
    }

    @Test func namesWithTheSameInitialsStayApart() {
        var content = machines
        content.machines[1].name = "Mac Server"
        let names = (content.machines as [any BlockEntity]).shortNames
        #expect(Set(names.values).count == 2)
        content.machines[1].name = content.machines[0].name
        #expect(Set((content.machines as [any BlockEntity]).shortNames.values).count == 2)
    }

    // MARK: Nothing to show

    func notices(_ connection: MenuContent.Connection, _ content: MenuContent = Sample.unconfigured, blocks: [Block]? = nil) -> [String] {
        var content = content
        content.connection = connection
        let entry = MenuBarEntry(name: "Main", columns: [MenuColumn(blocks: blocks ?? content.layout.menu)])
        return MenuView(content: content, entry: entry).notices().map(\.text)
    }

    @Test func aMenuNeverStaysBlank() {
        #expect(notices(.notConfigured) == ["No sources yet. Add one in Studio."])
        #expect(notices(.connecting) == ["Reading your sources…"])
        #expect(notices(.failed("The hub does not answer.")) == ["The hub does not answer."])
        #expect(notices(.live) == ["Your sources sent no numbers yet. Check them in Studio."])
        #expect(notices(.live, Sample.live, blocks: []) == ["This menu is empty. Add blocks in Studio."])
        #expect(notices(.live, Sample.live, blocks: [Block(.cpu, about: .machine("gone"))]) == ["Nothing in this menu has numbers yet. Check its sources in Studio."])
        #expect(notices(.live, Sample.live).isEmpty)
        // Numbers that are there stay, without a word about the source that is still connecting.
        #expect(notices(.connecting, Sample.live).isEmpty)
    }
}
