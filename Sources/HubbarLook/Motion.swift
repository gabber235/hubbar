// Records short videos of the views while their data changes, so the motion (numbers rolling,
// meters and bars sliding, colors turning) can be watched, not only the still result.
// Usage: HubbarLook motion <output folder>
//
// Each scene opens the view in a small borderless window and records only that window with
// ScreenCaptureKit, so other windows on the screen never end up in the video. It needs the
// Screen Recording permission for the process that runs it.

import AppKit
import HubbarUI
import ScreenCaptureKit
import SwiftUI

/// A view to record, and the data it steps through: one step every `beat`.
struct Scene {
    let name: String
    let steps: [MenuContent]
    let view: (MenuContent) -> AnyView
}

/// Holds the content a scene shows, so stepping it animates the view the way a live refresh does.
@MainActor @Observable
final class Stage {
    var content: MenuContent
    init(_ content: MenuContent) { self.content = content }
}

private struct StageView: View {
    let stage: Stage
    let view: (MenuContent) -> AnyView
    var body: some View { view(stage.content) }
}

@MainActor
func record(_ scenes: [Scene], to folder: URL, environment: @escaping (AnyView) -> AnyView, beat: Duration = .seconds(2)) async throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    for scene in scenes {
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            // The largest size any step takes, so the window never has to change size mid video.
            let size = scene.steps.reduce(CGSize.zero) { size, step in
                let fitting = NSHostingView(rootView: environment(scene.view(step))).fittingSize
                return CGSize(width: max(size.width, fitting.width), height: max(size.height, fitting.height))
            }
            let stage = Stage(scene.steps[0])
            let root = environment(AnyView(StageView(stage: stage, view: scene.view).frame(width: size.width, height: size.height, alignment: .top)))
            let host = NSHostingView(rootView: root)
            host.appearance = NSAppearance(named: appearance)
            host.frame = CGRect(origin: .zero, size: size)

            let window = MotionWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            window.appearance = host.appearance
            window.isReleasedWhenClosed = false
            window.hasShadow = false
            if let screen = NSScreen.main?.visibleFrame {
                window.setFrameOrigin(CGPoint(x: screen.minX + 20, y: screen.minY + 20))
            }
            // Behind every other window, so the person's own work stays on top; capturing a single
            // window records it even when it is covered.
            window.ignoresMouseEvents = true
            window.orderBack(nil)
            try await Task.sleep(for: .milliseconds(400))

            let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let target = shareable.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                throw CocoaError(.fileReadNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "Could not find the scene's window to record."])
            }
            let filter = SCContentFilter(desktopIndependentWindow: target)
            let configuration = SCStreamConfiguration()
            configuration.width = Int(host.frame.width * 2)
            configuration.height = Int(host.frame.height * 2)
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            configuration.showsCursor = false

            let file = folder.appending(path: name).appending(path: "\(scene.name).mp4")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: file)
            let output = SCRecordingOutputConfiguration()
            output.outputURL = file
            output.outputFileType = .mp4
            output.videoCodecType = .h264

            let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
            let recording = SCRecordingOutput(configuration: output, delegate: RecordingDelegate.shared)
            try stream.addRecordingOutput(recording)
            try await stream.startCapture()
            try await Task.sleep(for: beat)
            for step in scene.steps.dropFirst() {
                stage.content = step
                try await Task.sleep(for: beat)
            }
            try await stream.stopCapture()
            window.orderOut(nil)
            print(file.path(percentEncoded: false))
        }
    }
}

/// The scene's window. It sits behind the person's work and ignores their clicks, but SwiftUI asks
/// it where their pointer is when the view lays out, so a footer button they happen to point at
/// through the windows above lit up in the video. It reports the pointer far outside itself, so
/// their pointer never reaches the video, as their clicks already don't. The studio films' window
/// does the same; a shared film window type would hold this once for both.
private final class MotionWindow: NSWindow {
    override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: -10_000, y: -10_000) }
}

private final class RecordingDelegate: NSObject, SCRecordingOutputDelegate, Sendable {
    static let shared = RecordingDelegate()
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        FileHandle.standardError.write(Data("HubbarLook: recording failed: \(error)\n".utf8))
    }
}
