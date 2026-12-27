import Foundation
import HubbarHost
import HubbarProgram
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// A program's menu as someone uses it: drawn, and pressed through accessibility, with no pointer.
@MainActor
struct ProgramPressTests {
    private struct Live: SwiftUI.View {
        let runner: ProgramRunner
        var body: some SwiftUI.View { ProgramMenu(runner.surfaces["menu.x"], problem: runner.problem, press: { runner.press($0) }) }
    }

    @Test func `pressing a button in the menu changes what the menu and the menu bar show`() async throws {
        let runner = try ProgramRunner(ProgramText(name: "x", text: """
        use "std"
        let open = toggled("open", pressed("fold"))
        show "bar.x" = choose { "open" if open: label("unfolded") else "closed": label("folded") }
        show "menu.x" = column([button("Fold", press: "fold"), choose { "open" if open: label("the details") else "closed": hidden("folded") }])
        """)) { _ in .failure("nothing is asked for") }
        let screen = Screen(Live(runner: runner), size: CGSize(width: 300, height: 200))
        #expect(!screen.shows(.words("the details")))
        try await screen.press(.words("Fold"))
        try await eventually("the details show") { screen.shows(.words("the details")) }
        #expect(runner.surfaces["bar.x"]?.spoken == "unfolded")
    }

    @Test func `a problem is a sentence in the menu and only a sign in the menu bar`() throws {
        let trouble = HubbarProgram.View.trouble("FAILED the very long story of what went wrong with this one")
        let screen = Screen(ProgramMenu(trouble), size: CGSize(width: 300, height: 120))
        #expect(screen.texts.contains { $0.contains("the very long story") })
        let image = try #require(ProgramPicture.bar(trouble, .dark, scale: 2))
        #expect(image.size.width < 30)
        #expect(ProgramPicture.bar(.hidden("on purpose"), .dark, scale: 2) == nil)
    }

    @Test func `what a press would do outside is asked in the menu, and the answer goes back`() async throws {
        var answers: [Bool] = []
        let menu = ProgramMenu(.hidden("busy"), question: ProgramQuestion("Restart Forge?"), answer: { answers.append($0) })
        let screen = Screen(menu, size: CGSize(width: 300, height: 160))
        #expect(screen.shows(.words("Restart Forge?")))
        try await screen.press(.words("Do it"))
        try await screen.press(.words("Cancel"))
        #expect(answers == [true, false])
    }

    @Test func `the buttons under a menu stay in reach when what it shows is taller than the screen`() async throws {
        var gone: [String] = []
        let controls = ProgramMenu.Controls(openStudio: { gone.append("studio") }, lookInto: { gone.append("look") }, refresh: { gone.append("refresh") }, quit: { gone.append("quit") }, close: {})
        let tall = HubbarProgram.View.stack(.column, (0 ..< 60).map { .label("line \($0)", style: .body, tone: .normal) }, gap: nil, align: nil)
        let screen = Screen(ProgramMenu(tall, controls: controls, tallest: 300), size: CGSize(width: 420, height: 300))
        for name in ["Studio", "Look Into", "Refresh", "Quit"] {
            #expect(try #require(screen.find(.words(name))).frame.maxY <= 300)
            try await screen.press(.words(name))
        }
        #expect(gone == ["studio", "look", "refresh", "quit"])
    }

    @Test func `sweeping over a list opens only the part where the pointer comes to rest`() async throws {
        let state = BesideState(), rows = (0 ..< 8).map { _ in UUID() }
        func enter(_ row: Int) { state.enter(rows[row], .label("row \(row)", style: .body, tone: .normal), .zero) }
        enter(0)
        try await eventually("the first opens") { state.shown?.part == rows[0] }
        for row in 1 ..< 8 {
            state.leave()
            enter(row)
            #expect(state.shown?.part == rows[0])
        }
        try await eventually("the last one opens") { state.shown?.part == rows[7] }
        state.leave()
        try await eventually("it closes") { state.shown == nil }
    }

    @Test func `columns inside columns stay beside each other`() async throws {
        let runner = try ProgramRunner(ProgramText(name: "x", text: """
        func pair(a, b) { columns([label(a), label(b)]) }
        show "bar.x" = label("x")
        show "menu.x" = columns([pair("one", "two"), pair("three", "four")])
        """)) { _ in .failure("nothing is asked for") }
        let screen = Screen(Live(runner: runner), size: CGSize(width: 900, height: 200))
        let spots = try ["one", "two", "three", "four"].map { try #require(screen.find(.words($0))).frame }
        for (left, right) in zip(spots, spots.dropFirst()) { #expect(left.maxX <= right.minX) }
    }
}
