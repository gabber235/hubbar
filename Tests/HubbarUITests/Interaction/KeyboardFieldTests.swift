import AppKit
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// Where typing goes while a field is on its way into the window. Nothing here is ever on screen.
@MainActor
struct KeyboardFieldTests {
    @Observable final class Form {
        var old = "Claude"
        var new = ""
        var asked = false
        var endings: [KeyboardField.Ending] = []
    }

    struct FormView: View {
        @Bindable var form: Form

        var body: some View {
            VStack {
                KeyboardField(prompt: "Old", text: $form.old, font: .systemFont(ofSize: 13)) { form.endings.append($0) }
                if form.asked { KeyboardField(prompt: "New", text: $form.new, font: .systemFont(ofSize: 13)) { _ in } }
            }
        }
    }

    private func key(_ letter: String, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0
        ))
    }

    private func typed(in window: NSWindow) -> String? {
        ((window.firstResponder as? NSText)?.delegate as? NSTextField)?.placeholderString
    }

    @Test func aFieldHasTheKeyboardOnceItIsInTheWindow() async throws {
        let form = Form()
        let screen = Screen(FormView(form: form), size: CGSize(width: 300, height: 100))
        #expect(typed(in: screen.window) == "Old")

        form.asked = true
        try await screen.settle()

        #expect(typed(in: screen.window) == "New")
        #expect(form.endings == [.left])
    }

    /// Once the keeper has the keyboard no key reaches the old field, however late the new one is.
    @Test func keysTypedBeforeTheFieldIsThereAreKeptInOrder() throws {
        let form = Form()
        let screen = Screen(FormView(form: form), size: CGSize(width: 300, height: 100))
        let window = screen.window
        let keeper = KeyKeeper()
        window.contentView?.addSubview(keeper)

        keeper.keep()
        #expect(form.endings == [.left])
        for letter in ["a", "b", "c"] { window.sendEvent(try key(letter, in: window)) }

        #expect(form.old == "Claude")
        #expect(StudioUndoKey.isTyping(in: window))
        #expect(keeper.handOver().map(\.characters) == ["a", "b", "c"])
        keeper.letGo()
        #expect(!StudioUndoKey.isTyping(in: window))
    }
}
