import AppKit
@testable import HubbarUI
import HubbarStage
import Testing

/// Everything tested with keys, one at a time: only one window has the keyboard at once, and a line
/// that shows for seconds would be gone if they all took turns.
@Suite(.serialized) enum KeyTests {}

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

extension Screen {
    /// Sends one key to the studio or menu in the window: to its shortcuts first, as the app's event
    /// monitor does, and to whatever has the keyboard when it is none.
    func send(_ event: NSEvent) throws {
        guard let view = window.contentView?.descendant(ShortcutKeysView.self) else { throw StageError("nothing here takes keys") }
        if let left = view.handle(event) { window.sendEvent(left) }
    }

    /// Clicks a spot in the window, as a pointer would: whatever lies on top there takes it. Some
    /// controls (a text view on macOS 26) ask the app for the release inside the press and wait
    /// until it comes; they get it there. The others are sent it after.
    func click(_ point: CGPoint) throws {
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
            ) else { throw StageError("no click at \(point)") }
            return event
        }
        let (press, release) = (try event(.leftMouseDown), try event(.leftMouseUp))
        if let left = ClickedApp.offering(release, during: { window.sendEvent(press) }) { window.sendEvent(left) }
    }

    func send(_ chord: KeyChord) throws { try send(chord.event(in: window)) }

    /// Sends the keys of a shortcut and waits for what they change to be drawn.
    func press(_ shortcut: Shortcut) async throws {
        try send(shortcut.chords[0])
        try await settle()
    }
}

/// The app while a test clicks: whoever asks it for the release gets the click's own, and every
/// other question goes to the real app.
///
/// The release never goes through the app's real queue. The first time that is waited on, AppKit
/// starts to listen to the window server, and each event from there stops the main run loop. An app
/// runs it again, but a test process ends there, as if every test had passed.
private final class ClickedApp: NSApplication {
    private static var release: NSEvent?

    /// Does `work`, and gives the release back when nobody asked for it.
    static func offering(_ event: NSEvent, during work: () -> Void) -> NSEvent? {
        let app = NSApplication.shared, real: AnyClass? = object_getClass(app)
        release = event
        // It adds no storage, so the one app there is can be this for a while.
        object_setClass(app, ClickedApp.self)
        defer {
            if let real { object_setClass(app, real) }
            release = nil
        }
        work()
        return release
    }

    override func nextEvent(matching mask: NSEvent.EventTypeMask, until end: Date?, inMode mode: RunLoop.Mode, dequeue: Bool) -> NSEvent? {
        guard mask.contains(.leftMouseUp), let event = Self.release else {
            return super.nextEvent(matching: mask, until: end, inMode: mode, dequeue: dequeue)
        }
        if dequeue { Self.release = nil }
        return event
    }
}

extension NSView {
    func descendant<View: NSView>(_ kind: View.Type) -> View? {
        if let own = self as? View { return own }
        for child in subviews { if let found = child.descendant(kind) { return found } }
        return nil
    }
}
