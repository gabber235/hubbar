import AppKit
import HubbarStage
import HubbarUI
import Synchronization

/// The plays' window, which notes what reaches it and who has the keyboard.
final class PlayWindow: KeyedWindow {
    let trace = PlayTrace()

    override func sendEvent(_ event: NSEvent) {
        let kind: String? = switch event.type {
        case .leftMouseDown, .rightMouseDown: "press"
        case .leftMouseUp, .rightMouseUp: "release"
        default: nil
        }
        if let kind {
            let late = Int((ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000)
            trace.note("\(kind) reaches the window \(late) ms late, over \(PlayTrace.under(event.locationInWindow, in: self))")
        }
        super.sendEvent(event)
        if let kind { trace.note("\(kind) done, keyboard: \(PlayTrace.name(firstResponder))") }
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let before = PlayTrace.name(firstResponder)
        let took = super.makeFirstResponder(responder)
        trace.note("keyboard asked for \(PlayTrace.name(responder)): \(before) to \(PlayTrace.name(firstResponder))\(took ? "" : ", refused")")
        return took
    }
}

/// Delivers a play's key presses to its window. AppKit hands a key press to the real key window,
/// which a play's window never is, so a key would otherwise end with nobody and a beep. The studio
/// takes its own shortcuts in a key monitor of its own, and the order AppKit runs monitors in
/// changes as the studio's view is rebuilt. So this one leaves exactly those keys alone, by the
/// studio's own rule and the space bar it pans with, and hands every other key to the window as a person's would arrive.
enum PlayKeys {
    static weak var window: QuietWindow?
    /// The last marker that came out of the app's queue, and so everything sent before it.
    private(set) static var lastMarker = 0
    private static var sentMarker = 0
    static let markerSubtype: Int16 = 4_242
    private static var monitor: Any?

    static func nextMarker() -> Int {
        sentMarker += 1
        return sentMarker
    }

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .applicationDefined]) { event in
            if event.type == .applicationDefined {
                guard event.subtype.rawValue == markerSubtype else { return event }
                lastMarker = max(lastMarker, event.data1)
                return nil
            }
            guard let window, event.windowNumber == window.windowNumber else { return event }
            // The studio sees every key before the window does; here it may be second in line.
            if event.type == .keyDown { KeyboardReach.shared.note(event, in: window) }
            let pans = event.keyCode == Player.Key.space.code && !Shortcut.isTyping(in: window) && !KeyboardReach.holdsControl(in: window)
            let studioTakesIt = pans || Shortcut.pressed(event, in: window, at: .studio) != nil
            guard !studioTakesIt else { return event }
            window.sendEvent(event)
            return nil
        }
    }
}

/// Ends the run when a step stops making progress, so a stuck gesture fails within a minute and
/// names the last step, instead of holding CI until its job limit. It watches from its own thread,
/// since a stuck step usually holds the main thread.
nonisolated enum PlayWatchdog {
    private static let last = Mutex((step: "start", at: Date()))
    private static let limit: TimeInterval = 60

    static func mark(_ step: String) {
        last.withLock { $0 = (step, Date()) }
    }

    static func start() {
        Thread.detachNewThread {
            while true {
                Thread.sleep(forTimeInterval: 5)
                let (step, at) = last.withLock { $0 }
                if Date().timeIntervalSince(at) > limit {
                    print("FAIL the play stopped for \(Int(limit)) s after: \(step)")
                    exit(1)
                }
            }
        }
    }
}
