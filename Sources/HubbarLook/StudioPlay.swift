// Plays real pointer and key events into the studio canvas and films it, so a reviewer can watch
// wires being dragged, refused, undone and redone, and so the run fails when they do not work.
// Usage: HubbarLook studio <output folder>
//
// The studio sits in a window of its own that receives synthesized AppKit events through
// `NSWindow.sendEvent`, the same path a real mouse takes, so SwiftUI's gestures run for real. The
// person's own mouse and keyboard are never touched. Recording needs the Screen Recording
// permission for the process that runs it.

import AppKit
import HubbarCore
import HubbarSample
import HubbarUI
import ScreenCaptureKit
import SwiftUI

/// The studio's editable state, as the app keeps it.
@MainActor @Observable
final class StudioStage {
    var layout: HubbarCore.Layout
    var budgets: [Config.Budget]

    init(layout: HubbarCore.Layout, budgets: [Config.Budget]) {
        self.layout = layout
        self.budgets = budgets
    }

    var content: MenuContent {
        var content = Sample.live
        content.layout = layout
        content.pools = Pool.resolve(budgets: budgets, accounts: content.accounts)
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
            actions: StudioActions(replaceBudgets: { budgets in
                stage.budgets = budgets
                return nil
            })
        )
    }
}

/// Takes the first click even while this tool is not the active app, so the script never has to
/// take focus away from whatever the person is doing.
private final class PlayHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A window that can take key events while borderless, without making the app active.
private final class PlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
func playStudio(to folder: URL) async throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    NSApplication.shared.setActivationPolicy(.accessory)

    // Nodes at fixed spots, so the script knows where every port and card is.
    var layout = Sample.live.layout
    let spots: [String: CanvasPoint] = [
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
    layout.canvas.positions = spots
    let stage = StudioStage(layout: layout, budgets: Sample.budgets)
    let size = CGSize(width: 1200, height: 800)
    let viewport = CanvasViewport()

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
    if let screen = NSScreen.main?.visibleFrame {
        window.setFrameOrigin(CGPoint(x: screen.minX + 20, y: screen.minY + 20))
    }
    window.orderFrontRegardless()
    window.makeKey()
    try await Task.sleep(for: .milliseconds(600))

    /// A world point on the canvas, as a point in the window (AppKit's origin is bottom left).
    func at(_ world: CGPoint) -> CGPoint {
        let screen = viewport.screenPoint(for: CanvasPoint(x: world.x, y: world.y))
        return CGPoint(x: screen.x, y: size.height - screen.y)
    }
    /// The center of a source or pool card's output dot.
    func outPort(_ node: String) -> CGPoint {
        let spot = spots[node]!
        return at(CGPoint(x: spot.x + 243, y: spot.y + 45))
    }
    func inside(_ node: String) -> CGPoint {
        let spot = spots[node]!
        return at(CGPoint(x: spot.x + 120, y: spot.y + 70))
    }

    func mouse(_ type: NSEvent.EventType, _ point: CGPoint) {
        let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        )!
        window.sendEvent(event)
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
    func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags) async throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            )!
            // Queued like a real key press, so the app reads it as its current event.
            NSApplication.shared.postEvent(event, atStart: false)
        }
        try await Task.sleep(for: .milliseconds(700))
    }
    func snapshot(_ name: String) throws {
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "\(name).png"))
    }

    var failures: [String] = []
    func check(_ ok: Bool, _ what: String) {
        print("\(ok ? "PASS" : "FAIL") \(what)")
        if !ok { failures.append(what) }
    }
    func machineBlocks() -> Int {
        stage.layout.items[0].columns[0].blocks.filter { $0.subject == .machine("mac-studio") }.count
    }

    // Record the window while the script runs.
    let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let target = shareable.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
        throw CocoaError(.fileReadNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "Could not find the studio window to record."])
    }
    let configuration = SCStreamConfiguration()
    configuration.width = Int(size.width * 2)
    configuration.height = Int(size.height * 2)
    configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
    configuration.showsCursor = false
    let file = folder.appending(path: "studio-wires.mp4")
    try? FileManager.default.removeItem(at: file)
    let output = SCRecordingOutputConfiguration()
    output.outputURL = file
    output.outputFileType = .mp4
    output.videoCodecType = .h264
    let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration, delegate: nil)
    try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: PlayRecordingDelegate.shared))
    try await stream.startCapture()
    try await Task.sleep(for: .seconds(1))
    try snapshot("1-before")

    // 1. Drag a wire from the Mac Studio machine to the Main menu bar item: it shows that machine.
    try await drag(from: outPort("source:mac-studio"), to: inside("item:main"))
    try snapshot("2-machine-linked")
    check(machineBlocks() == 1, "dragging Mac Studio onto Main adds a Mac Studio block")

    // 2. Drag the Mac Studio wire onto a pool: refused, with the reason on screen.
    try await drag(from: outPort("source:mac-studio"), to: inside("pool:claude-spare"), hold: .milliseconds(1200))
    try snapshot("3-refused")
    check(stage.budgets == Sample.budgets, "a machine dropped on a pool changes no budget")

    // 3. Drag the hub's wire onto the codex-c pool: the hub's other Codex account joins it, and
    // the Claude accounts stay in the pools they are in.
    try await drag(from: outPort("source:hub"), to: inside("pool:c"))
    try snapshot("4-hub-into-codex")
    let codex = stage.budgets.first { $0.id == "c" }?.steps.first
    let others = stage.budgets.filter { $0.id != "c" }
    check(codex == .accounts(["c", "d"]) && others == Sample.budgets, "dragging the hub onto codex-c gathers codex-d into it, and nothing else")

    // 4. Undo twice with Command Z: the budgets, then the machine block, come back.
    try await key("z", code: 6, flags: .command)
    check(stage.budgets == Sample.budgets, "Command Z puts the budgets back")
    try await key("z", code: 6, flags: .command)
    try snapshot("5-undone")
    check(machineBlocks() == 0, "a second Command Z removes the Mac Studio block again")

    // 5. Redo with Shift Command Z.
    try await key("z", code: 6, flags: [.command, .shift])
    try snapshot("6-redone")
    check(machineBlocks() == 1, "Shift Command Z brings the Mac Studio block back")

    // 6. Click the Mac Studio wire to select it, then Unlink in the inspector: the block goes.
    func click(_ point: CGPoint) async throws {
        mouse(.leftMouseDown, point)
        try await Task.sleep(for: .milliseconds(40))
        mouse(.leftMouseUp, point)
        try await Task.sleep(for: .milliseconds(600))
    }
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
    try await click(at(onWire))
    try snapshot("7-link-selected")
    try await click(CGPoint(x: 1030, y: size.height - 94)) // the Unlink button
    try snapshot("8-unlinked")
    check(machineBlocks() == 0, "selecting the wire and pressing Unlink removes the Mac Studio block")

    try await Task.sleep(for: .seconds(1))
    try await stream.stopCapture()
    window.orderOut(nil)
    print(file.path(percentEncoded: false))
    if !failures.isEmpty {
        throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "\(failures.count) studio checks failed"])
    }
}

private final class PlayRecordingDelegate: NSObject, SCRecordingOutputDelegate, Sendable {
    static let shared = PlayRecordingDelegate()
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        FileHandle.standardError.write(Data("HubbarLook: recording failed: \(error)\n".utf8))
    }
}
