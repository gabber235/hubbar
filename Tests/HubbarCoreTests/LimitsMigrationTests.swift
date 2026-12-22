import Foundation
@testable import HubbarCore
import Testing

/// Layouts saved before every limit showed by default.
struct LimitsMigrationTests {
    func saved(_ panel: String, version: Int = 3) throws -> Layout {
        let json = """
        {"version":\(version),"items":[{"id":"main","columns":[{"id":"c","blocks":[
          {"id":"b","show":[{"metric":"outlook","options":{"look":"bar"}}],"about":"each:budget"},
          {"id":"a","show":["provider",{"metric":"used","options":{"look":"ring","number":"off","window":"all"}}],"about":"each:account"},
          {"id":"w","show":[{"metric":"used","options":{"window":"weekly"}}],"about":"each:account"}]}]}],
         "hoverPanels":[{"id":"h","trigger":"pool","blocks":[\(panel)]}]}
        """
        return try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
    }

    @Test func aSavedLayoutGetsTheLimitsNobodyChoseAgainst() throws {
        let layout = try saved(#"{"id":"n","show":["name"]},{"id":"t","show":["today"]}"#)
        #expect(layout.menu.map(\.shows) == [Block.Topic.budget.rowMetrics, [.init(.provider), .init(.savedResets), .init(.used)], [.init(.used, ["window": "weekly"])]])
        #expect(layout.hoverPanels[0].blocks.map(\.id) == ["n", "h-limits", "h-saved-resets", "t"])
        #expect(try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout)) == layout)
    }

    @Test func aPanelKeepsItsOwnLimitsAndAnEmptyOneStaysEmpty() throws {
        #expect(try saved("").hoverPanels[0].blocks.isEmpty)
        #expect(try saved(#"{"id":"u","show":[{"metric":"used","options":{"window":"weekly"}}]}"#).hoverPanels[0].blocks.map(\.id) == ["u", "h-saved-resets"])
        // From version 4 on, a panel without limits is one they were taken out of.
        #expect(try saved(#"{"id":"n","show":["name"]}"#, version: 4).hoverPanels[0].blocks.map(\.id) == ["n"])
    }

    /// From blocks of a fixed kind to version 4: the panel's own limits stay as they were picked,
    /// and saved resets, which no one could have picked yet, stand after them.
    @Test func aVersionTwoFileGetsSavedResetsInItsPanelAndItsAccountRows() throws {
        let json = #"""
        {"version":2,
         "items":[{"id":"main","columns":[{"id":"c","blocks":[{"id":"accounts","kind":"accounts","width":"wide"}]}]}],
         "hoverPanels":[{"id":"h","trigger":"pool","blocks":[
          {"id":"name","kind":"name","width":"wide"},
          {"id":"used","kind":"used","width":"wide","options":{"count":"down","look":"againstTime"}},
          {"id":"today","kind":"today","width":"wide"}, {"id":"pace","kind":"pace"}, {"id":"perDay","kind":"perDay"},
          {"id":"days","kind":"days","width":"wide"}, {"id":"pastDays","kind":"pastDays","width":"wide"},
          {"id":"spend","kind":"spend"}, {"id":"models","kind":"models"}]}]}
        """#
        let layout = try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
        let panel = layout.hoverPanels[0].blocks
        #expect(panel.map(\.id) == ["name", "used", "h-saved-resets", "today", "pace", "perDay", "days", "pastDays", "spend", "models"])
        #expect(panel[1].shows == [.init(.used, ["count": "down", "look": "againstTime"])])
        #expect(panel[2].shows == [.init(.savedResets)])
        #expect(layout.menu.map(\.shows) == [Block.Topic.account.rowMetrics])
        // Saved as version 4, it is not touched again: what is taken out then stays out.
        var without = layout
        without.hoverPanels[0].blocks.remove(at: 2)
        #expect(try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(without)) == without)
    }
}
