// Plays real pointer and key events into the studio canvas and films it, so a reviewer can watch
// wires being dragged, refused, undone and redone, and areas, notes and saved views being used,
// and so the run fails when they do not work.
// Usage: HubbarLook studio <output folder>
//
// The studio sits in a window of its own that receives synthesized AppKit events through the
// app's event queue, the same path a real mouse takes, so SwiftUI's gestures run for real. The
// person's own mouse and keyboard are never touched. Recording needs the Screen Recording
// permission for the process that runs it.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI
import ScreenCaptureKit
import SwiftUI
import Synchronization

/// The studio's editable state, as the app keeps it.
@MainActor @Observable
final class StudioStage {
    var layout: HubbarCore.Layout
    var budgets: [Config.Budget]
    /// How many times the studio saved budgets, so a script can tell one save from several.
    var budgetSaves = 0
    /// Outlooks added to the sample's, for pools a script's budgets play out as.
    let outlooks: [String: PoolOutlook]
    /// The sources, when a script starts from its own instead of the sample's; the studio adds to
    /// them.
    var sources: [SourceConfig]?
    /// Source health and last good reads laid over the sample's, for a script about a source that
    /// can't be read.
    var health: [String: SourceHealth] = [:]
    var lastSeen: [String: Date] = [:]
    /// What the editor's Test connection answers, and how many times it was asked.
    var testAnswer = SourceCheck(ok: true, words: "Connected.")
    var tests = 0

    init(layout: HubbarCore.Layout, budgets: [Config.Budget], outlooks: [String: PoolOutlook] = [:], sources: [SourceConfig]? = nil) {
        self.layout = layout
        self.budgets = budgets
        self.outlooks = outlooks
        self.sources = sources
    }

    var content: MenuContent {
        var content = Sample.live
        if let sources { content.sources = sources }
        content.layout = layout
        content.pools = Pool.resolve(budgets: budgets, accounts: content.accounts)
        content.outlooks.merge(outlooks) { _, added in added }
        content.sourceHealth.merge(health) { _, added in added }
        content.lastSeen = lastSeen
        return content
    }
}

private struct StudioStageView: View {
    @Bindable var stage: StudioStage

    var body: some View {
        InfiniteCanvasStudio(
            layout: $stage.layout,
            content: stage.content,
            configuredBudgets: stage.budgets,
            actions: StudioActions(
                upsertSource: { source, _ in
                    stage.sources?.append(source)
                    return nil
                },
                replaceBudgets: { budgets in
                    stage.budgets = budgets
                    stage.budgetSaves += 1
                    return nil
                },
                testSource: { _, _ in
                    stage.tests += 1
                    return stage.testAnswer
                }
            ),
            thisMac: "Mac Studio"
        )
    }
}

/// Takes the first click even while this tool is not the active app, so the script never has to
/// take focus away from whatever the person is doing.
private final class PlayHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Delivers the script's key presses to the film's window. AppKit hands a key press to the real
/// key window, and the film's window never is one (so the person's keyboard stays with their own
/// app), so a key would otherwise end with nobody and a beep. The studio takes its own shortcuts
/// (undo, redo, Escape) in a key monitor of its own, and the order AppKit runs monitors in changes
/// as the studio's view is rebuilt. So this one leaves exactly those keys alone, by the studio's
/// own rule, and hands every other key to the window as a person's key press would arrive.
@MainActor
enum PlayKeys {
    fileprivate static weak var window: PlayWindow?
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            guard let window, event.windowNumber == window.windowNumber else { return event }
            let studioTakesIt = StudioUndoKey(event) != nil && !(window.firstResponder is NSText)
            guard !studioTakesIt else { return event }
            window.sendEvent(event)
            return nil
        }
    }
}

/// The film's window. It never becomes the real key window, so the person's keyboard stays with
/// their own app, yet it tells SwiftUI it is key so focus, text fields and key handling behave as
/// they would for someone using the studio. The script's events reach it through the app's queue.
private final class PlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var isKeyWindow: Bool { true }

    /// Where the person's own pointer is, always far outside this window. The window ignores their
    /// clicks, but SwiftUI reads this when the canvas lays out to decide what lies under the
    /// pointer, so a block they happen to point at through the windows above lit up in the film's
    /// pictures, and a picture taken after the camera moved could differ from one taken before.
    /// Like ignoring their clicks, this keeps their pointer out of the film for as long as the
    /// window sits on their screen; the script's own events never set hover, so nothing relies on it.
    override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: -10_000, y: -10_000) }

    /// Keys that reached the end of the responder chain with nothing to handle them. AppKit would
    /// beep for each; the film counts them instead and fails, so it never makes a sound.
    private(set) var unhandledKeys: [String] = []

    override func noResponder(for eventSelector: Selector) {
        if let event = NSApp.currentEvent, event.type == .keyDown {
            unhandledKeys.append("key code \(event.keyCode)")
        }
    }
}

/// Ends the film when a step stops making progress, so a stuck gesture fails within a minute and
/// names the last step, instead of holding CI until its job limit. It watches from its own thread,
/// since a stuck step usually holds the main thread.
enum PlayWatchdog {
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
                    print("FAIL the film stopped for \(Int(limit)) s after: \(step)")
                    exit(1)
                }
            }
        }
    }
}

/// Nodes at fixed spots, so the scripts know where every port and card is.
let studioSpots: [String: CanvasPoint] = [
    "source:hub": CanvasPoint(x: 40, y: 40),
    "source:antigravity": CanvasPoint(x: 40, y: 180),
    "source:mac-studio": CanvasPoint(x: 40, y: 320),
    "source:openrouter": CanvasPoint(x: 40, y: 460),
    "pool:claude": CanvasPoint(x: 360, y: 40),
    "pool:claude-spare": CanvasPoint(x: 360, y: 180),
    "pool:c": CanvasPoint(x: 360, y: 320),
    "pool:d": CanvasPoint(x: 360, y: 460),
    "item:main": CanvasPoint(x: 700, y: 40),
    "hover:pool-default": CanvasPoint(x: 1500, y: 40),
]

/// One studio window with a stage, the events a script plays into it, and its recording.
@MainActor
final class StudioRig {
    let stage: StudioStage
    let size = CGSize(width: 1200, height: 800)
    /// The camera the studio opens with, which the scripts' world points assume.
    let viewport = CanvasViewport()
    private let folder: URL
    private let window: PlayWindow
    private let host: NSView
    private var stream: SCStream?
    private(set) var failures: [String] = []

    init(stage: StudioStage, folder: URL) async throws {
        self.stage = stage
        self.folder = folder
        let host = PlayHost(rootView: StudioStageView(stage: stage)
            .environment(\.locale, Sample.locale)
            .environment(\.timeZone, Sample.utc)
            .environment(\.calendar, Sample.calendar)
            .frame(width: size.width, height: size.height))
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: size)
        let window = PlayWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = host.appearance
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        // The window sits on the person's screen while it films. Their own pointer must never
        // reach it: one real click whose release lands elsewhere leaves SwiftUI holding a canvas
        // pan, and every scripted drag after it pans instead of linking. The script's events come
        // through the app's own queue, which this does not affect.
        window.ignoresMouseEvents = true
        if let screen = NSScreen.main?.visibleFrame {
            window.setFrameOrigin(CGPoint(x: screen.minX + 20, y: screen.minY + 20))
        }
        // Behind every other window: the person keeps working on top while it films. Screen
        // capture of a single window records it even when it is covered.
        window.orderBack(nil)
        self.window = window
        self.host = host
        PlayKeys.window = window
        try await Task.sleep(for: .milliseconds(600))
    }

    /// A world point on the canvas, as a point in the window (AppKit's origin is bottom left).
    func at(_ world: CGPoint) -> CGPoint {
        // The canvas starts under the live menu bar strip.
        let screen = viewport.screenPoint(for: CanvasPoint(x: world.x, y: world.y))
        return CGPoint(x: screen.x, y: size.height - InfiniteCanvasStudio.liveBarHeight - screen.y)
    }

    /// A point given from the window's top left, as AppKit wants it.
    func window(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x, y: size.height - y)
    }

    func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks,
            pressure: type == .leftMouseUp || type == .rightMouseUp ? 0 : 1
        )!
        PlayWatchdog.mark("\(type) at \(Int(point.x)), \(Int(point.y))")
        // Queued like a real click rather than handed to the window: a text field that takes a
        // press waits in its own loop for the release to come through the app's queue, and a
        // release handed straight to the window never reaches that loop.
        NSApplication.shared.postEvent(event, atStart: false)
    }

    func drag(from start: CGPoint, to end: CGPoint, hold: Duration = .milliseconds(700)) async throws {
        mouse(.leftMouseDown, start)
        try await Task.sleep(for: .milliseconds(60))
        for step in 1 ... 40 {
            let t = Double(step) / 40
            mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
            try await Task.sleep(for: .milliseconds(16))
        }
        try await Task.sleep(for: hold)
        mouse(.leftMouseUp, end)
        try await Task.sleep(for: .milliseconds(500))
    }

    func click(_ point: CGPoint) async throws {
        mouse(.leftMouseDown, point)
        try await Task.sleep(for: .milliseconds(40))
        mouse(.leftMouseUp, point)
        try await Task.sleep(for: .milliseconds(600))
    }

    /// A right click, posted to the film's window like every other click.
    func rightClick(_ point: CGPoint) async throws {
        mouse(.rightMouseDown, point)
        try await Task.sleep(for: .milliseconds(40))
        mouse(.rightMouseUp, point)
        try await Task.sleep(for: .milliseconds(600))
    }

    /// A click with Control held, which a Mac reads as a right click.
    func controlClick(_ point: CGPoint) async throws {
        mouse(.leftMouseDown, point, flags: .control)
        try await Task.sleep(for: .milliseconds(40))
        mouse(.leftMouseUp, point, flags: .control)
        try await Task.sleep(for: .milliseconds(600))
    }

    /// Two clicks in quick succession, as a person selects a word.
    func doubleClick(_ point: CGPoint) async throws {
        for clicks in 1 ... 2 {
            mouse(.leftMouseDown, point, clicks: clicks)
            try await Task.sleep(for: .milliseconds(40))
            mouse(.leftMouseUp, point, clicks: clicks)
            try await Task.sleep(for: .milliseconds(60))
        }
        try await Task.sleep(for: .milliseconds(500))
    }

    func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags) async throws {
        post(characters, code: code, flags: flags)
        try await Task.sleep(for: .milliseconds(700))
    }

    /// Types `text` one character at a time, as a person would.
    func type(_ text: String) async throws {
        for character in text {
            post(String(character), code: 0, flags: [])
            try await Task.sleep(for: .milliseconds(70))
        }
        try await Task.sleep(for: .milliseconds(400))
    }

    private func post(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            )!
            PlayWatchdog.mark("key \(code)")
            // Queued like a real key press, so the app reads it as its current event.
            NSApplication.shared.postEvent(event, atStart: false)
        }
    }

    /// The window's pixels inside `rect`, or all of it. The host view is flipped, so `rect` counts
    /// from the window's top left, unlike the click points `at` and `window` give.
    func pixels(_ rect: CGRect? = nil) -> NSBitmapImageRep {
        let area = rect ?? host.bounds
        let rep = host.bitmapImageRepForCachingDisplay(in: area)!
        host.cacheDisplay(in: area, to: rep)
        return rep
    }

    func snapshot(_ name: String) throws {
        try pixels().representation(using: .png, properties: [:])!.write(to: folder.appending(path: "\(name).png"))
    }

    func check(_ ok: Bool, _ what: String) {
        print("\(ok ? "PASS" : "FAIL") \(what)")
        PlayWatchdog.mark(what)
        if !ok { failures.append(what) }
    }

    /// Starts filming the window into `name` in the output folder.
    func record(_ name: String) async throws -> URL {
        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let target = shareable.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "Could not find the studio window to record."])
        }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width * 2)
        configuration.height = Int(size.height * 2)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.showsCursor = false
        let file = folder.appending(path: name)
        try? FileManager.default.removeItem(at: file)
        let output = SCRecordingOutputConfiguration()
        output.outputURL = file
        output.outputFileType = .mp4
        output.videoCodecType = .h264
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration, delegate: nil)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: PlayRecordingDelegate.shared))
        try await stream.startCapture()
        self.stream = stream
        try await Task.sleep(for: .seconds(1))
        return file
    }

    /// Stops filming and closes the window.
    func finish() async throws {
        try await Task.sleep(for: .seconds(1))
        try await stream?.stopCapture()
        check(window.unhandledKeys.isEmpty, "every key pressed reached something that handles it (unhandled: \(window.unhandledKeys.joined(separator: " ")))")
        PlayKeys.window = nil
        window.orderOut(nil)
    }
}

@MainActor
func playStudio(to folder: URL) async throws {
    // Each check line reaches the log as it happens, so a film that stops part way shows where.
    setlinebuf(stdout)
    PlayWatchdog.start()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    PlayKeys.install()
    NSApplication.shared.setActivationPolicy(.accessory)
    let failures = try await playStudioWires(to: folder) + playStudioAreas(to: folder) + playStudioBudget(to: folder) + playStudioMenu(to: folder) + playStudioFind(to: folder) + playStudioAddHere(to: folder) + playStudioStart(to: folder) + playStudioAlerts(to: folder) + playStudioErrors(to: folder)
    if !failures.isEmpty {
        throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "\(failures.count) studio checks failed"])
    }
}

/// The wires film: wires dragged, refused, undone, redone and unlinked. Returns the failed checks.
@MainActor
private func playStudioWires(to folder: URL) async throws -> [String] {
    var layout = Sample.live.layout
    layout.canvas.positions = studioSpots
    let stage = StudioStage(layout: layout, budgets: Sample.budgets)
    let rig = try await StudioRig(stage: stage, folder: folder)

    /// The center of a source or pool card's output dot.
    func outPort(_ node: String) -> CGPoint {
        let spot = studioSpots[node]!
        return rig.at(CGPoint(x: spot.x + 243, y: spot.y + 45))
    }
    func inside(_ node: String) -> CGPoint {
        let spot = studioSpots[node]!
        return rig.at(CGPoint(x: spot.x + 120, y: spot.y + 70))
    }
    func machineBlocks() -> Int {
        stage.layout.items[0].columns[0].blocks.filter { $0.subject == .machine("mac-studio") }.count
    }

    let file = try await rig.record("studio-wires.mp4")
    try rig.snapshot("1-before")

    // 1. Drag a wire from the Mac Studio machine to the Main menu bar item: it shows that machine.
    try await rig.drag(from: outPort("source:mac-studio"), to: inside("item:main"))
    try rig.snapshot("2-machine-linked")
    rig.check(machineBlocks() == 1, "dragging Mac Studio onto Main adds a Mac Studio block")

    // 2. Drag the Mac Studio wire onto a pool: refused, with the reason on screen.
    try await rig.drag(from: outPort("source:mac-studio"), to: inside("pool:claude-spare"), hold: .milliseconds(1200))
    try rig.snapshot("3-refused")
    rig.check(stage.budgets == Sample.budgets, "a machine dropped on a pool changes no budget")

    // 3. Drag the hub's wire onto the codex-c pool: the hub's other Codex account joins it, and
    // the Claude accounts stay in the pools they are in.
    try await rig.drag(from: outPort("source:hub"), to: inside("pool:c"))
    try rig.snapshot("4-hub-into-codex")
    let codex = stage.budgets.first { $0.id == "c" }?.steps.first
    let others = stage.budgets.filter { $0.id != "c" }
    rig.check(codex == .accounts(["c", "d"]) && others == Sample.budgets, "dragging the hub onto codex-c gathers codex-d into it, and nothing else")

    // 4. Undo twice with Command Z: the budgets, then the machine block, come back.
    try await rig.key("z", code: 6, flags: .command)
    rig.check(stage.budgets == Sample.budgets, "Command Z puts the budgets back")
    try await rig.key("z", code: 6, flags: .command)
    try rig.snapshot("5-undone")
    rig.check(machineBlocks() == 0, "a second Command Z removes the Mac Studio block again")

    // 5. Redo with Shift Command Z.
    try await rig.key("z", code: 6, flags: [.command, .shift])
    try rig.snapshot("6-redone")
    rig.check(machineBlocks() == 1, "Shift Command Z brings the Mac Studio block back")

    // 6. Click the Mac Studio wire to select it, then Unlink in the editor that opens on the wire:
    // the block goes.
    // The wire is a curve from the card's output dot to the menu's input dot, drawn the way the
    // canvas draws it; a point early on it lies in the gap between the sources and the pools.
    let p0 = CGPoint(x: 40 + 244, y: 320 + 44), p3 = CGPoint(x: 700, y: 40 + 58)
    let dx = max(55, abs(p3.x - p0.x) * 0.48)
    let c1 = CGPoint(x: p0.x + dx, y: p0.y), c2 = CGPoint(x: p3.x - dx, y: p3.y)
    let t = 0.08, u = 1 - t
    let onWire = CGPoint(
        x: u * u * u * p0.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p3.x,
        y: u * u * u * p0.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p3.y
    )
    try await rig.click(rig.at(onWire))
    try rig.snapshot("7-link-selected")
    try await rig.click(rig.window(334, 281)) // the Unlink button, under the wire's middle
    try rig.snapshot("8-unlinked")
    rig.check(machineBlocks() == 0, "selecting the wire and pressing Unlink removes the Mac Studio block")

    try await rig.finish()
    print(file.path(percentEncoded: false))
    return rig.failures
}

private final class PlayRecordingDelegate: NSObject, SCRecordingOutputDelegate, Sendable {
    static let shared = PlayRecordingDelegate()
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        FileHandle.standardError.write(Data("HubbarLook: recording failed: \(error)\n".utf8))
    }
}
