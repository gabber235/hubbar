import HubbarCore
import HubbarSample
import HubbarStage
import HubbarUI
import SwiftUI
import Testing

@MainActor
struct BlockInspectorTests {
    @Test func machineHistoryFitsTheBlockInspector() async throws {
        var content = Sample.live
        let history = content.machines[0].history
        content.machines[0].history = (0 ..< 180).map { history[$0 % history.count] }
        let block = Block(.memory, about: .machine("mac-studio"), width: .wide)
        let screen = Screen(InspectorStill(block: block, on: .menu, content: content), size: CGSize(width: 340, height: 1500))
        for label in ["Bar", "Ring", "Heat strip", "Remove block"] {
            let frame = try await screen.element(.words(label)).frame
            #expect(frame.minX >= 0)
            #expect(frame.maxX <= screen.size.width)
        }
        try await screen.press(.words("Heat strip"))
        #expect(screen.find(.words("Heat strip"))?.isSelected == true)
    }
}
