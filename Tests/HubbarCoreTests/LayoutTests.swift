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
        layout.menuBar.append(Block(id: "x", .cpu, about: .each(.machine), width: .wide, options: ["k": "v"]))
        try store.save(layout)
        #expect(try store.load() == layout)
    }

    /// Positions saved before keys were built from typed nodes still load under the same nodes,
    /// and save back as the same text.
    @Test func savedCanvasPositionsKeepTheirKeys() throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let saved = #"{"items":[{"id":"main","name":"Main"}],"canvas":{"positions":{"source:hub":{"x":1,"y":2},"pool:claude":{"x":3,"y":4},"item:main":{"x":5,"y":6},"hover:pool-default":{"x":7,"y":8}}}}"#
        try Data(saved.utf8).write(to: file)
        let store = LayoutStore(file: file)

        var layout = try store.load()
        #expect(layout.canvas[.source("hub")] == CanvasPoint(x: 1, y: 2))
        #expect(layout.canvas[.pool("claude")] == CanvasPoint(x: 3, y: 4))
        #expect(layout.canvas[.item("main")] == CanvasPoint(x: 5, y: 6))
        #expect(layout.canvas[.hover("pool-default")] == CanvasPoint(x: 7, y: 8))

        layout.canvas[.pool("claude")] = CanvasPoint(x: 9, y: 9)
        try store.save(layout)
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        let positions = (written?["canvas"] as? [String: Any])?["positions"] as? [String: Any]
        #expect(Set(positions?.keys ?? [:].keys) == ["source:hub", "pool:claude", "item:main", "hover:pool-default"])
    }

    @Test func handWrittenBlocksNeedOnlyAKind() throws {
        let json = #"{"menuBar":[{"kind":"used"},{"kind":"outlook","subject":"pool:codex","width":"compact"}],"menu":[],"hover":[]}"#
        let layout = try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
        #expect(layout.menuBar.map(\.shows) == [[.init(.used)], [.init(.outlook)]])
        #expect(layout.menuBar[0].subject == .inUse)
        #expect(layout.menuBar[0].width == .regular)
        #expect(layout.menuBar[1].subject == .pool("codex"))
    }

    /// A metric or topic this version does not know stays as a newer one wrote it.
    @Test func whatANewerVersionWroteSurvivesARoundTrip() throws {
        for block in [
            #"{"id":"a","kind":"sparkline","options":{"hours":"24"}}"#,
            #"{"id":"a","show":[{"metric":"sparkline","options":{"hours":"24"}}],"about":"satellite:one"}"#,
        ] {
            let json = #"{"menuBar":[\#(block)],"menu":[],"hover":[]}"#
            let layout = try JSONDecoder().decode(Layout.self, from: Data(json.utf8))
            let again = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout))
            #expect(again == layout)
            #expect(again.menuBar[0].shows == [.init(Metric(rawValue: "sparkline"), ["hours": "24"])])
            #expect(block.contains("kind") || again.menuBar[0].subject.text == "satellite:one")
        }
    }
}
