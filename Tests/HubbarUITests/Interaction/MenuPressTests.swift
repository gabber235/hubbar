import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// What the menu's own controls do.
@MainActor
struct MenuPressTests {
    private func screen(_ content: MenuContent, open: @escaping () -> Void = {}, refresh: (() -> Void)? = nil) -> Screen {
        Screen(MenuView(content: content, openConnection: open, refresh: refresh), size: CGSize(width: 320, height: 700))
    }

    @Test func theFooterOpensTheStudioAndReadsAgain() async throws {
        var (opened, refreshed) = (0, 0)
        let screen = screen(Sample.live, open: { opened += 1 }, refresh: { refreshed += 1 })
        try await screen.press(.words("Studio"))
        try await screen.press(.words("Refresh"))
        #expect(opened == 1 && refreshed == 1)
    }

    @Test func aMenuThatCannotReadOffersNoRefresh() async throws {
        let screen = screen(Sample.live)
        _ = try await screen.element(.words("Quit"))
        #expect(!screen.shows(.words("Refresh")))
    }

    @Test func aProblemOpensTheStudio() async throws {
        var opened = 0
        var content = Sample.unconfigured
        content.connection = .failed("The hub does not answer.")
        try await screen(content, open: { opened += 1 }).press(.words("The hub does not answer."))
        #expect(opened == 1)
    }
}
