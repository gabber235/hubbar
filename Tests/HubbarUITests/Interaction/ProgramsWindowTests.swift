import Foundation
import HubbarProgram
import HubbarSample
import HubbarStage
import HubbarUI
import Testing

/// The programs window as someone uses it, over the sample's machines.
@MainActor
struct ProgramsWindowTests {
    private let model: ProgramsModel
    private let screen: Screen

    init() throws {
        let model = try Sample.programsModel()
        self.model = model
        screen = Screen(ProgramsView(model), size: CGSize(width: 1180, height: 740))
    }

    private func value(_ name: String) throws -> String {
        let knob = try #require(model.program?.program?.knobs.first { $0.name == name })
        return knob.value
    }

    @Test func `pressing a box tells what it is now and which rule gave it`() async throws {
        #expect(screen.shows(.words("Choose a box to see what it is now and why.")))
        let memory = try #require(screen.texts.first { $0.hasPrefix("memory, ") })
        try await screen.press(.words(memory))
        #expect(model.frame != nil)
        #expect(!screen.shows(.words("Choose a box to see what it is now and why.")))
        #expect(model.entry == ["atlas"])

        model.look(into: "shown")
        try await screen.settle()
        #expect(screen.texts.contains { $0.contains("\"highest score\" otherwise") })
        #expect(screen.texts.contains { $0.contains("\"forge\"") })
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

    @Test func `an adjustment is written into the program, and undo takes it back`() async throws {
        model.side = .adjust
        try await screen.settle()
        let knob = try #require(model.program?.program?.knobs.first { $0.name == "hold of attention" })
        model.adjust(knob, to: "30s")
        #expect(try value("hold of attention") == "30s")
        #expect(model.problem == nil)
        try await screen.press(.words("Undo last"))
        #expect(try value("hold of attention") == "10s")
    }

    @Test func `an adjustment that can't be is told and changes nothing`() async throws {
        let knob = try #require(model.program?.program?.knobs.first { $0.name == "hold of attention" })
        model.adjust(knob, to: "soon")
        try await screen.settle()
        let problem = try #require(model.problem)
        #expect(screen.texts.contains { $0.contains(problem) })
        #expect(try value("hold of attention") == "10s")
    }

    @Test func `a program that doesn't build says why where its map would be`() async throws {
        try await screen.press(.words("weather, has a problem"))
        #expect(screen.shows(.words("This program doesn't run")))
        #expect(screen.texts.contains { $0.contains("there is no \"temprature\"") })
        #expect(!screen.shows(.words("Look back")))
    }
}
