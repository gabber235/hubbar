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
        #expect(layout.menu.map(\.shows) == [Block.Topic.budget.rowMetrics, [.init(.provider), .init(.used)], [.init(.used, ["window": "weekly"])]])
        #expect(layout.hoverPanels[0].blocks.map(\.id) == ["n", "h-limits", "h-saved-resets", "t"])
        #expect(try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout)) == layout)
    }

    @Test func panelsThatAreEmptyOrHaveLimitsStay() throws {
        #expect(try saved("").hoverPanels[0].blocks.isEmpty)
        #expect(try saved(#"{"id":"u","show":[{"metric":"used","options":{"window":"weekly"}}]}"#).hoverPanels[0].blocks.map(\.id) == ["u"])
        // From version 4 on, a panel without limits is one they were taken out of.
        #expect(try saved(#"{"id":"n","show":["name"]}"#, version: 4).hoverPanels[0].blocks.map(\.id) == ["n"])
    }
}
