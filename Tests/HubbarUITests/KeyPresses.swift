import AppKit
@testable import HubbarUI
import HubbarStage

extension KeyChord {
    /// The press of these keys on a US keyboard, sent to nobody yet.
    @MainActor func event(in window: NSWindow) throws -> NSEvent {
        let shifted: [Character: Character] = ["?": "/", "+": "="]
        var held = held
        let typed: String
        switch key {
        case let .character(character):
            if shifted[character] != nil { held.insert(.shift) }
            typed = held.contains(.shift) ? character.uppercased() : String(character)
        case .up: typed = "\u{F700}"
        case .down: typed = "\u{F701}"
        case .left: typed = "\u{F702}"
        case .right: typed = "\u{F703}"
        case .enter: typed = "\r"
        case .escape: typed = "\u{1b}"
        case .delete: typed = "\u{7f}"
        case .tab: typed = held.contains(.shift) ? "\u{19}" : "\t"
        }
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: held.flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: typed, charactersIgnoringModifiers: typed,
            isARepeat: false, keyCode: key.codes.first ?? Self.usCodes[typed.lowercased().first ?? " "] ?? 0
        )
        guard let event else { throw StageError("\(mark) is no key press") }
        return event
    }

    /// Where letters and marks are on a US keyboard.
    static let usCodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "+": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, ",": 43, "/": 44, "?": 44, "n": 45, "m": 46, ".": 47, " ": 49,
    ]
}

extension NSView {
    func descendant<View: NSView>(_ kind: View.Type) -> View? {
        if let own = self as? View { return own }
        for child in subviews { if let found = child.descendant(kind) { return found } }
        return nil
    }
}
