import Foundation
import HubbarProgram
import HubbarSample
import HubbarStage
import HubbarUI
import Testing

/// The window as someone uses it, over the sample's machines and budgets.
@MainActor
struct ProgramsWindowTests {
    private let model: ProgramsModel
    private let screen: Screen
    private let hint = "Click anything in the menu to see why it says that."

    init() throws {
        let model = try Sample.programsModel()
        self.model = model
        screen = Screen(ProgramsView(model), size: CGSize(width: 1320, height: 800))
    }

    private func value(_ name: String) throws -> String {
        try #require(model.program?.program?.knobs.first { $0.name == name }).value
    }

    private func headline() throws -> String {
        model.chosen = "usage"
        return try #require(screen.texts.first { $0.hasPrefix("Enough for") } ?? model.frame?["menu.usage"]?.spoken.firstMatch(of: /Enough for [0-9.]+ usual days/).map { String($0.output) })
    }

    @Test func `a click in the menu tells why, and leads down through the code and back`() async throws {
        #expect(screen.shows(.words(hint)))
        let headline = try headline()
        try await screen.settle()
        try await screen.press(.words(headline))
        #expect(!screen.shows(.words(hint)))
        #expect(model.trail.map(\.title) == [headline])
        #expect(screen.texts.contains { $0.hasPrefix("Because ") })

        let step = try #require(screen.texts.first { $0.hasPrefix("enough of Claude, ") })
        try await screen.press(.words(step))
        #expect(model.trail.map(\.title) == [headline, "enough"])

        // One further down: what `enough` is made of.
        let graph = try #require(model.shown?.graph)
        let line = try #require(graph.code.first { $0.name == "enough" && $0.kind == .defined }?.place.line)
        let next = try #require(graph.code.first { $0.place.line == line && $0.kind == .used && $0.definition != nil })
        model.follow(next, ["Claude"])
        try await screen.settle()
        #expect(model.trail.last?.title == next.name)
        #expect(model.trail.count == 3)

        try await screen.press(.words(headline))
        #expect(model.trail.count == 1)
    }

    @Test func `the code opens at the line that was asked for`() async throws {
        model.chosen = "usage"
        try await screen.settle()
        let graph = try #require(model.shown?.graph)
        let used = try #require(graph.code.last { $0.name == "enough" && $0.kind == .used })
        model.follow(used, ["Claude"])
        try await eventually("the line is on screen") { screen.texts.contains("enough") && screen.texts.contains("days") }
        #expect(!screen.texts.contains { $0.contains("How freely you can work") })
    }

    @Test func `every word someone can follow leads to a word that is there`() throws {
        for name in ["machines", "usage"] {
            model.chosen = name
            let graph = try #require(model.shown?.graph)
            for mark in graph.code where mark.definition != nil || mark.given != nil {
                let before = model.trail.count
                model.follow(mark, [])
                #expect(model.trail.count > before, "\(name) \(mark.place) \(mark.name)")
                model.back(to: -1)
            }
        }
    }

    @Test func `looking back shows what was, and going back to now what is`() async throws {
        let now = model.frame?["bar.machines"]
        try await screen.press(.words("Look back"))
        try await eventually("the past shows") { screen.shows(.words("Back to now")) }
        #expect(model.frame?["bar.machines"] == now)
        model.place = 0
        try await screen.settle()
        #expect(model.frame?["bar.machines"] != now)
        try await screen.press(.words("Back to now"))
        #expect(screen.shows(.words("Look back")))
        #expect(model.frame?["bar.machines"] == now)
    }

    @Test func `an adjustment is written into the program, keeps the place, and undo takes it back`() async throws {
        let graph = try #require(model.shown?.graph)
        let shown = try #require(graph.code.first { $0.name == "shown" && $0.kind == .used })
        model.follow(shown, [])
        let knob = try #require(model.program?.program?.knobs.first { $0.name == "hold of attention" })
        model.adjust(knob, to: "30s")
        try await screen.settle()
        #expect(try value("hold of attention") == "30s")
        #expect(model.problem == nil)
        #expect(model.trail.last?.title == "shown")
        try await screen.press(.words("Undo last"))
        #expect(try value("hold of attention") == "10s")
        #expect(!screen.shows(.words("Undo last")))
    }

    @Test func `an adjustment that can't be is told and changes nothing`() async throws {
        let knob = try #require(model.program?.program?.knobs.first { $0.name == "hold of attention" })
        model.adjust(knob, to: "soon")
        try await screen.settle()
        let problem = try #require(model.problem)
        #expect(screen.texts.contains { $0.contains(problem) })
        #expect(try value("hold of attention") == "10s")
    }

    @Test func `a program that doesn't build says why where its menu would be`() async throws {
        try await screen.press(.words("weather, has a problem"))
        #expect(screen.shows(.words("This program doesn't run")))
        #expect(screen.texts.contains { $0.contains("there is no \"temprature\"") })
        #expect(!screen.shows(.words("Look back")))
    }
}
