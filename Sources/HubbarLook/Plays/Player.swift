import AppKit
import HubbarCore
import HubbarStage
import HubbarUI

/// Plays one script into a studio window: aims at elements by name, sends real AppKit events
/// through the app's own queue as a mouse and keyboard would, and checks what they did.
///
/// The person's own pointer and keyboard are never touched. The window sits behind everything,
/// never becomes key and never beeps (`QuietWindow`).
final class Player {
    let stage: StudioStage
    let screen: Screen
    let film: Film?
    private(set) var failures: [String] = []
    private let trace: PlayTrace
    private var window: QuietWindow { screen.window }
    /// The right click menu that would be open now. A real one would open over the person's own
    /// windows and wait for their mouse.
    private(set) var menu: NSMenu?

    init(_ play: Play, filmingInto folder: URL?) {
        stage = play.stage()
        var trace = PlayTrace()
        screen = stage.screen(animated: folder != nil) { content in
            let window = PlayWindow(content: content)
            trace = window.trace
            return window
        }
        self.trace = trace
        let window = screen.window
        film = folder.map { Film(window, file: $0.appending(path: "studio-\(play.name).mp4")) }
        window.showBehindEverything()
        PlayKeys.window = window
        StudioMenu.show = { [weak self] menu, _, _ in self?.menu = menu }
    }

    // MARK: Checks

    /// Checks that `condition` comes true.
    func check(_ what: String, _ condition: () -> Bool) async throws {
        do {
            try await eventually(what, within: .seconds(5), condition)
            pass(what)
        } catch {
            fail(what)
        }
        try await film?.beat()
    }

    /// Checks that `condition` still holds once everything came to rest, for what must not happen.
    func checkStill(_ what: String, _ condition: () -> Bool) async throws {
        try await screen.settle()
        if condition() { pass(what) } else { fail(what) }
        try await film?.beat()
    }

    private func pass(_ what: String) {
        print("PASS \(what)")
        PlayWatchdog.mark(what)
    }

    func fail(_ what: String) {
        print("FAIL \(what)")
        PlayWatchdog.mark(what)
        failures.append(what)
        trace.print(window, screen.root)
        let picture = FileManager.default.temporaryDirectory.appending(path: "hubbar-play-failed-\(failures.count).png")
        if (try? screen.picture().write(to: picture)) != nil { print("     the window then: \(picture.path(percentEncoded: false))") }
    }

    // MARK: Where things are

    /// An element once it shows and stopped moving.
    func element(_ query: Query, in container: Query? = nil) async throws -> Element {
        try await screen.settle()
        return try await screen.element(query, inside: container)
    }

    func middle(of query: Query, in container: Query? = nil) async throws -> CGPoint {
        let frame = try await element(query, in: container).frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// A point of the window counted from its top left, for spots on the bare canvas.
    func bare(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: screen.size.height - y) }

    /// The canvas point under a spot of the window, told from where a box on the canvas shows now.
    func world(_ point: CGPoint) async throws -> CanvasPoint {
        let id = "source:hub", zoom = CanvasViewport.defaultZoom
        let spot = stage.layout.canvas.positions[id] ?? CanvasPoint(x: 0, y: 0)
        let shown = try await screen.element(.id(id)).frame
        return CanvasPoint(x: spot.x + (point.x - shown.minX) / zoom, y: spot.y + (shown.maxY - point.y) / zoom)
    }

    // MARK: Right click menus

    /// Picks a line of the open right click menu, or of a menu inside it.
    func choose(_ titles: String...) async throws {
        guard var open = menu else { throw StageError("no right click menu is open") }
        menu = nil
        for title in titles.dropLast() {
            guard let inner = open.item(withTitle: title)?.submenu else { throw StageError("the menu has no \(title)") }
            open = inner
        }
        let index = titles.last.map(open.indexOfItem(withTitle:)) ?? -1
        guard index >= 0, open.item(at: index)?.isEnabled == true else { throw StageError("the menu can't do \(titles.joined(separator: ", ")): \(open.items.map(\.title))") }
        open.performActionForItem(at: index)
        try await screen.settle()
        try await film?.beat()
    }

    // MARK: Pointer

    enum Button { case left, right, control }

    func click(_ query: Query, in container: Query? = nil, with button: Button = .left, times: Int = 1, holding held: NSEvent.ModifierFlags = []) async throws {
        let frame = try await element(query, in: container).frame
        trace.note("click \(query) at \(PlayTrace.text(frame))")
        try await click(CGPoint(x: frame.midX, y: frame.midY), with: button, times: times, holding: held)
        trace.note("clicked \(query), now at \(PlayTrace.text((container.map { screen.find($0)?.first(query) } ?? screen.find(query))?.frame))")
    }

    func click(_ point: CGPoint, with button: Button = .left, times: Int = 1, holding held: NSEvent.ModifierFlags = []) async throws {
        trace.spot = point
        let flags = button == .control ? held.union(.control) : held
        let (down, up): (NSEvent.EventType, NSEvent.EventType) = button == .right ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
        for count in 1 ... times {
            mouse(down, point, clicks: count, flags: flags)
            try await Task.sleep(for: .milliseconds(20))
            mouse(up, point, clicks: count, flags: flags)
            try await delivered()
        }
        try await screen.settle()
        try await film?.beat()
    }

    /// `holding` keeps the button down for that long at the end, for a drag that keeps the canvas
    /// moving; any other waits there until everything came to rest.
    func drag(from start: CGPoint, to end: CGPoint, holding: Duration? = nil, flags: NSEvent.ModifierFlags = []) async throws {
        mouse(.leftMouseDown, start, flags: flags)
        for step in 1 ... 30 {
            let t = Double(step) / 30
            mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), flags: flags)
            try await Task.sleep(for: film == nil ? .milliseconds(4) : .milliseconds(20))
        }
        try await delivered()
        if let holding { try await Task.sleep(for: holding) } else { try await screen.settle() }
        try await film?.beat()
        mouse(.leftMouseUp, end, flags: flags)
        try await delivered()
        try await screen.settle()
        try await film?.beat()
    }

    /// A trackpad swipe up over `point`, which moves the content under it up.
    func scroll(over point: CGPoint) async throws {
        for _ in 0 ..< 20 {
            // A mouse move made for this window carries the window; turned into a scroll it still
            // does, where a scroll made from scratch goes to whatever window is in front.
            guard let move = mouseEvent(.mouseMoved, point, clicks: 0, flags: []).cgEvent else { throw StageError("no event to scroll with") }
            move.type = .scrollWheel
            move.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            move.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -12)
            move.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -1)
            guard let event = NSEvent(cgEvent: move) else { throw StageError("no event to scroll with") }
            post(event, "scroll at \(point)")
            try await Task.sleep(for: film == nil ? .milliseconds(4) : .milliseconds(16))
        }
        try await delivered()
        try await screen.settle()
        try await film?.beat()
    }

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
        post(mouseEvent(type, point, clicks: clicks, flags: flags), "\(type) at \(Int(point.x)), \(Int(point.y))")
    }

    private func mouseEvent(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int, flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks,
            pressure: type == .leftMouseUp || type == .rightMouseUp ? 0 : 1
        )!
    }

    // MARK: Keys

    enum Key {
        case letter(Character), enter, escape, space, delete, tab, up, down, left, right

        var characters: String {
            switch self {
            case let .letter(letter): String(letter)
            case .enter: "\r"
            case .escape: "\u{1b}"
            case .space: " "
            case .delete: "\u{7f}"
            case .tab: "\t"
            case .up: "\u{F700}"
            case .down: "\u{F701}"
            case .left: "\u{F702}"
            case .right: "\u{F703}"
            }
        }

        var code: UInt16 {
            switch self {
            case .letter("z"): 6
            case .letter("k"): 40
            case .letter("n"): 45
            case .letter: 0
            case .enter: 36
            case .escape: 53
            case .space: 49
            case .delete: 51
            case .tab: 48
            case .up: 126
            case .down: 125
            case .left: 123
            case .right: 124
            }
        }
    }

    func press(_ key: Key, _ flags: NSEvent.ModifierFlags = []) async throws {
        send(key, flags)
        try await delivered()
        try await screen.settle()
        try await film?.beat()
    }

    /// Types into whatever has focus, one character at a time.
    func type(_ text: String) async throws {
        let unhandled = window.unhandledKeys.count
        trace.note("types \(text.count) keys, keyboard: \(PlayTrace.name(window.firstResponder))")
        for character in text {
            send(.letter(character), [])
            try await delivered()
            if film != nil { try await Task.sleep(for: .milliseconds(50)) }
        }
        trace.note("typed, \(window.unhandledKeys.count - unhandled) not handled, keyboard: \(PlayTrace.name(window.firstResponder))")
        try await screen.settle()
        try await film?.beat()
    }

    /// Presses a key and types without a pause in between: every key is waiting before the app takes
    /// the first, as when a person is quicker than a busy Mac.
    func press(_ key: Key, _ flags: NSEvent.ModifierFlags, thenAtOnce keys: [Key]) async throws {
        send(key, flags)
        for key in keys { send(key, []) }
        try await delivered()
        try await screen.settle()
        try await film?.beat()
    }

    /// Keeps the space bar down, with the pointer at `point`, while `body` plays.
    func holdingSpace(at point: CGPoint, _ body: () async throws -> Void) async throws {
        send(.space, [], at: point, [.keyDown])
        try await delivered()
        try await body()
        send(.space, [], at: point, [.keyUp])
        try await delivered()
    }

    private func send(_ key: Key, _ flags: NSEvent.ModifierFlags, at point: CGPoint = .zero, _ types: [NSEvent.EventType] = [.keyDown, .keyUp]) {
        for type in types {
            let event = NSEvent.keyEvent(
                with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key.characters,
                charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.code
            )!
            post(event, "key \(key)")
        }
    }

    // MARK: Events

    /// Queued like a real event rather than handed to the window: a text field that takes a press
    /// waits in its own loop for the release to come through the app's queue.
    private func post(_ event: NSEvent, _ what: String) {
        PlayWatchdog.mark(what)
        NSApplication.shared.postEvent(event, atStart: false)
    }

    /// Waits until the app took every event sent so far: a marker queued behind them came out.
    private func delivered() async throws {
        let marker = PlayKeys.nextMarker()
        let event = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0, context: nil, subtype: PlayKeys.markerSubtype, data1: marker, data2: 0
        )!
        NSApplication.shared.postEvent(event, atStart: false)
        try await eventually("the app takes the events") { PlayKeys.lastMarker >= marker }
    }

    func finish() async throws {
        let unhandled = window.unhandledKeys
        if unhandled.isEmpty { pass("every key pressed was handled") } else { fail("nothing handled \(unhandled.joined(separator: ", "))") }
        defer {
            PlayKeys.window = nil
            window.orderOut(nil)
        }
        try await film?.stop()
    }
}

/// One play's film, with the pauses that let a person follow it.
final class Film {
    private let window: NSWindow
    private let file: URL
    private var recording: FilmRecording?

    init(_ window: NSWindow, file: URL) {
        self.window = window
        self.file = file
    }

    func start() async throws {
        recording = try await FilmRecording(window, to: file)
        try await Task.sleep(for: .seconds(1))
    }

    func beat() async throws { try await Task.sleep(for: .milliseconds(450)) }

    func stop() async throws {
        try await Task.sleep(for: .milliseconds(700))
        try await recording?.stop()
        print(file.path(percentEncoded: false))
    }
}
