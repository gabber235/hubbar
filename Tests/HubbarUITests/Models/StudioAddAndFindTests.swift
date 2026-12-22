import AppKit
import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// The one Add menu and Find or do anything: what each makes and finds, and how typed words rank.
@MainActor
struct StudioAddAndFindTests {
    /// A layout the studio edits through a binding, and what it asked the app to save.
    @MainActor
    final class Stage {
        var layout: HubbarCore.Layout
        var budgets: [[Config.Budget]] = []
        var sources: [SourceConfig] = []

        init(_ layout: HubbarCore.Layout) {
            self.layout = layout
        }

        func studio(content: MenuContent) -> InfiniteCanvasStudio {
            InfiniteCanvasStudio(
                layout: Binding(get: { self.layout }, set: { self.layout = $0 }),
                content: content,
                actions: StudioActions(
                    upsertSource: { source, _ in
                        self.sources.append(source)
                        return nil
                    },
                    replaceBudgets: { budgets in
                        self.budgets.append(budgets)
                        return nil
                    }
                )
            )
        }
    }

    @Test func typedWordsMustStartWordsAndTitlesRankFirst() {
        func command(_ title: String, _ detail: String) -> StudioCommand {
            StudioCommand(id: title, title: title, detail: detail, symbol: "circle", group: .goTo) {}
        }
        let commands = [
            command("Claude", "Budget"),
            command("Claude spare", "Budget"),
            command("codex-d", "Budget"),
            command("Show everything", "Fit all boxes in view"),
        ]
        #expect(StudioCommand.matching("", in: commands).map(\.title) == commands.map(\.title))
        #expect(StudioCommand.matching("cl sp", in: commands).map(\.title) == ["Claude spare"])
        #expect(StudioCommand.matching("codex d", in: commands).map(\.title) == ["codex-d"])
        #expect(StudioCommand.matching("budget", in: commands).map(\.title) == ["Claude", "Claude spare", "codex-d"])
        #expect(StudioCommand.matching("laude", in: commands).isEmpty)
        // A word starting the title beats one that only starts the detail.
        let ranked = StudioCommand.matching("fit", in: [command("Fit to window", "Zoom"), command("Show everything", "Fit all boxes")])
        #expect(ranked.map(\.title) == ["Fit to window", "Show everything"])
        #expect(StudioCommand.score("ever", title: "Show everything", detail: "") == 2)
        #expect(StudioCommand.score("show", title: "Show everything", detail: "") == 3)
    }

    /// A new menu bar item is about what was chosen, and shows it right away.
    @Test func aNewItemStartsWithWhatItIsAbout() throws {
        let content = Sample.small
        for (choice, topic) in [(StudioItemChoice.budgets, Block.Topic.budget), (.machines, .machine), (.credits, .credit)] {
            let stage = Stage(content.layout)
            stage.studio(content: content).addItem(choice, at: CanvasPoint(x: 1, y: 2))
            let item = try #require(stage.layout.items.last)
            #expect(item.menuBar.allSatisfy { $0.subject.topic == topic && BlockView.shows($0, content, on: .menuBar) })
            #expect(item.columns[0].blocks.contains { $0.subject == .each(topic) && BlockView.shows($0, content) })
            #expect(stage.layout.canvas[.item(item.id)] == CanvasPoint(x: 1, y: 2))
        }
        let stage = Stage(content.layout)
        stage.studio(content: content).addItem(.empty, at: CanvasPoint(x: 0, y: 0))
        #expect(stage.layout.items.last?.menuBar.isEmpty == true && stage.layout.items.last?.columns.flatMap(\.blocks).isEmpty == true)
    }

    /// Every kind in the Add menu makes one thing of that kind and selects it; a source and a
    /// budget go to the app to save.
    @Test func theAddMenuMakesEachKind() {
        let content = Sample.small
        let stage = Stage(content.layout)
        let studio = stage.studio(content: content)
        let items = stage.layout.items.count
        let panels = stage.layout.hoverPanels.count

        studio.add(.menuBarItem)
        studio.add(.hoverPanel)
        studio.add(.area)
        studio.add(.note)
        studio.add(.budget)
        studio.add(.source)
        studio.add(.block)
        for choice in StudioSourceChoice.allCases {
            studio.addSource(choice.kind)
        }

        #expect(stage.layout.items.count == items + 1)
        #expect(stage.layout.hoverPanels.count == panels + 1)
        #expect(stage.layout.canvas.areas.count == 1)
        #expect(stage.layout.canvas.notes.count == 1)
        #expect(stage.budgets.last?.last?.name == "New budget")
        #expect(stage.sources.map(\.kind) == [.cliProxy] + StudioSourceChoice.allCases.map(\.kind))
        for kind in StudioAddKind.allCases {
            #expect(!kind.title.isEmpty && !kind.summary.isEmpty && !kind.symbol.isEmpty)
        }
        for choice in StudioSourceChoice.allCases {
            #expect(!choice.title.isEmpty && !choice.summary.isEmpty && !choice.symbol.isEmpty)
        }
    }

    /// Find or do anything offers every box and saved view, every kind to add, and the studio's
    /// actions; running one does what it says.
    @Test func findOffersEveryBoxAndRunsWhatItFinds() throws {
        let content = Sample.small
        var layout = content.layout
        layout.canvas.areas = [CanvasArea(id: "coding", title: "Coding", x: 20, y: 20, width: 320, height: 300, tint: .green)]
        layout.canvas.notes = [CanvasNote(id: "plan", text: "Plan\nClaude first", x: 400, y: 600), CanvasNote(id: "blank", x: 0, y: 0)]
        layout.canvas.views = [CanvasView(id: "v1", name: "Morning", camera: CanvasCamera(x: 0, y: 0, zoom: 1))]
        let stage = Stage(layout)
        let studio = stage.studio(content: content.with(layout))
        let commands = studio.commands
        let ids = Set(commands.map(\.id))

        for source in content.sources { #expect(ids.contains("go:source:\(source.id)")) }
        for item in layout.items { #expect(ids.contains("go:item:\(item.id)")) }
        for panel in layout.hoverPanels { #expect(ids.contains("go:hover:\(panel.id)")) }
        #expect(ids.isSuperset(of: ["go:area:coding", "go:note:plan", "go:note:blank", "view:v1", "add:hoverPanel", "do:Arrange", "do:Save view"]))
        #expect(commands.first { $0.id == "go:note:plan" }?.title == "Plan")
        #expect(commands.first { $0.id == "go:note:blank" }?.title == "Empty note")

        let addPanel = try #require(StudioCommand.matching("add hover", in: commands).first)
        #expect(addPanel.id == "add:hoverPanel")
        let panels = stage.layout.hoverPanels.count
        addPanel.run()
        #expect(stage.layout.hoverPanels.count == panels + 1)

        try #require(commands.first { $0.id == "do:Save view" }).run()
        #expect(stage.layout.canvas.views.count == 2)

        // Going somewhere and the camera actions change no layout.
        let before = stage.layout
        for command in commands where command.group == .goTo || ["do:Zoom in", "do:Zoom out", "do:Zoom to 100%", "do:Zoom to selection", "do:Show everything", "do:Undo", "do:Redo"].contains(command.id) {
            command.run()
        }
        #expect(stage.layout == before)
    }

    /// Going to a box finds where it sits: an area or note from the canvas, any other box from
    /// its spot.
    @Test func goingToABoxFindsWhereItSits() throws {
        let content = Sample.small
        var layout = content.layout
        layout.canvas.areas = [CanvasArea(id: "coding", title: "Coding", x: 20, y: 30, width: 320, height: 300, tint: .green)]
        layout.canvas.notes = [CanvasNote(id: "plan", text: "Plan", x: 400, y: 600)]
        layout.canvas.positions["item:\(layout.items[0].id)"] = CanvasPoint(x: 700, y: 40)
        let studio = Stage(layout).studio(content: content.with(layout))

        #expect(studio.scene.frame(of: .area("coding")) == CGRect(x: 20, y: 30, width: 320, height: 300))
        #expect(studio.scene.frame(of: .note("plan"))?.origin == CGPoint(x: 400, y: 600))
        #expect(studio.scene.frame(of: .menuItem(layout.items[0].id))?.origin == CGPoint(x: 700, y: 40))
        #expect(studio.scene.frame(of: .area("gone")) == nil)
        #expect(studio.scene.frame(of: .link("a->b")) == nil)
    }

    /// A double tap with two fingers brings the box under it close, and the next shows everything.
    @Test func aSmartZoomGoesInAndOutAgain() throws {
        let content = Sample.small
        let studio = Stage(content.layout).studio(content: content)
        func tap(_ world: CGPoint) { studio.smartZoom(at: studio.camera.viewport.screenPoint(for: CanvasPoint(x: world.x, y: world.y))) }
        let card = try #require(studio.scene.frame(of: .source(content.sources[0].id)))
        tap(CGPoint(x: card.midX, y: card.midY))
        let close = studio.camera.viewport
        #expect(close == CanvasViewport.fit(bounds: card, in: studio.camera.room, closest: 1))
        tap(CGPoint(x: card.midX, y: card.midY))
        #expect(studio.camera.viewport == CanvasViewport.fit(bounds: studio.scene.bounds, in: studio.camera.room))
        // On nothing at all it shows everything too.
        studio.camera.zoom(to: 2)
        tap(CGPoint(x: -5000, y: -5000))
        #expect(studio.camera.viewport.zoom < 1)
    }

    /// The Add menu, its source choices, Find or do anything and the live menu bar draw without a
    /// layout loop.
    @Test func thePanelsSayWhatTheyOffer() async throws {
        let content = Sample.small
        var layout = content.layout
        _ = layout.addMenuBarItem(name: "Empty bar")
        let preview = content.with(layout)
        for (add, find, words) in [(true, false, ["Menu bar item", "Hover panel", "Note"]), (false, true, ["Go to", "Claude, Account", "Add an area"])] {
            try await draw(InfiniteCanvasStudio(layout: .constant(layout), content: preview, selection: .menuItem(layout.items[0].id), addMenuPlace: add ? .toolbar : nil, commandsOpen: find), 1100, 760, says: words)
        }
        try await draw(StudioAddMenu(add: { _ in }, addSource: { _ in }, close: {}, choosingSource: true), 1100, 760, says: ["CLIProxy", "OpenRouter"])
        let nothing = StudioCommand(id: "x", title: "Arrange", detail: "Tidy", symbol: "circle", group: .act) {}
        try await draw(StudioCommandPalette(commands: [nothing], close: {}, query: "zzz"), 1100, 760, says: ["Nothing fits \"zzz\""])
        try await draw(StudioLiveMenuBar(items: layout.items, content: preview, selectedItemID: layout.items[0].id, open: { _ in }), 1100, 48, says: ["Empty bar"])
    }
}
