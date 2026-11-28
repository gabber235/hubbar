import Foundation
import Testing
@testable import HubbarCore

struct LayoutTests {
    func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "hubbar-layout-\(UUID().uuidString)").appending(path: "layout.json")
    }

    @Test func missingFileIsTheStandardLayout() throws {
        #expect(try LayoutStore(file: tempFile()).load() == .standard)
    }

    @Test func savedLayoutLoadsBack() throws {
        let store = LayoutStore(file: tempFile())
        var layout = Layout.standard
        layout.menuBar.append(Block(id: "x", kind: .gauge, subject: .pool("codex"), width: .wide, options: ["k": "v"]))
        try store.save(layout)
        #expect(try store.load() == layout)
    }

    @Test func handWrittenBlocksNeedOnlyAKind() throws {
        let json = #"{"menuBar":[{"kind":"used"},{"kind":"outlook","subject":"pool:codex","width":"compact"}],"menu":[],"hover":[]}"#
        let layout = try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
        #expect(layout.menuBar.map(\.kind) == [.used, .outlook])
        #expect(layout.menuBar[0].subject == .inUse)
        #expect(layout.menuBar[0].width == .regular)
        #expect(layout.menuBar[1].subject == .pool("codex"))
    }

    @Test func unknownKindsSurviveARoundTrip() throws {
        let json = #"{"menuBar":[{"id":"a","kind":"sparkline","options":{"hours":"24"}}],"menu":[],"hover":[]}"#
        let layout = try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
        let again = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout))
        #expect(again.menuBar[0].kind.rawValue == "sparkline")
        #expect(again.menuBar[0].options == ["hours": "24"])
    }
}
