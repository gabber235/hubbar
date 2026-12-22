import Foundation
@testable import HubbarCore
import Testing

/// Layouts of version 4, which said the same limits under Budgets and again under Accounts.
struct OneListMigrationTests {
    let budgets = #"{"id":"b","show":[{"metric":"outlook","options":{"look":"bar"}},"used"],"about":"each:budget","width":"wide"}"#
    let accounts = #"{"id":"a","show":["provider","plan","savedResets","used"],"about":"each:account","width":"wide"}"#

    func saved(_ menu: String..., panel: String = "", version: Int = 4) throws -> Layout {
        let json = """
        {"version":\(version),"items":[{"id":"main","columns":[{"id":"c","blocks":[\(menu.joined(separator: ","))]}]}],
         "hoverPanels":[{"id":"h","trigger":"pool","blocks":[\(panel)]}]}
        """
        return try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
    }

    @Test func theTwoDefaultListsBecomeOneThatSaysEverything() throws {
        let layout = try saved(budgets, accounts)
        #expect(layout.menu.map(\.id) == ["b"])
        #expect(layout.menu[0].shows == Block.Topic.budget.rowMetrics)
        // What the accounts said, the budgets say now: the mark, the plan, saved resets and every limit.
        let said = Set(layout.menu[0].shows.map(\.metric))
        #expect(said.isSuperset(of: Block.Topic.account.rowMetrics.map(\.metric)))
        #expect(try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout)) == layout)
    }

    @Test func aChangedListStaysAsItIs() throws {
        let ownBudgets = #"{"id":"b","show":["outlook"],"about":"each:budget","width":"wide"}"#
        let kept = try saved(ownBudgets, accounts)
        #expect(kept.menu.map(\.shows) == [[.init(.outlook)], Block.Topic.account.rowMetrics])

        let ownAccounts = #"{"id":"a","show":["provider","used"],"about":"each:account","width":"wide"}"#
        #expect(try saved(budgets, ownAccounts).menu.map(\.id) == ["b", "a"])
        #expect(try saved(accounts).menu.map(\.id) == ["a"])
    }

    @Test func theNameKeepsItsResetUnlessEveryLimitIsListed() throws {
        let name = #"{"id":"n","show":["name"],"width":"wide"}"#
        #expect(try saved(panel: name).hoverPanels[0].blocks[0].shows == [.init(.name)])
        #expect(try saved(panel: name + #","{"id":"u","show":["used"],"width":"wide"}"#.replacing(#","{"#, with: ",{")).hoverPanels[0].blocks[0].shows == [.init(.name, ["reset": "off"])])
    }

    @Test func aLayoutOfThisVersionIsNotTouched() throws {
        #expect(try saved(budgets, accounts, version: Layout.version).menu.map(\.id) == ["b", "a"])
    }

    @Test func theStandardMenuSaysEachLimitOnce() {
        let lists = Layout.standard.menu.filter { $0.isList && $0.shows.contains { $0.metric == .used } }
        #expect(lists.map(\.subject) == [.each(.budget)])
    }
}
