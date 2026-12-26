import Foundation
import HubbarHost
import HubbarProgram
import HubbarStage
import HubbarUI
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
