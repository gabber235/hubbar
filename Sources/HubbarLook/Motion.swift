// Records short videos of the views while their data changes, so the motion (numbers rolling,
// meters and bars sliding, colors turning) can be watched, not only the still result.
// Usage: HubbarLook motion <output folder>
//
// Each scene opens the view in a small borderless window and records only that window with
// ScreenCaptureKit, so other windows on the screen never end up in the video. It needs the
// Screen Recording permission for the process that runs it.

import AppKit
import HubbarUI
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

            let window = FilmWindow(content: host)
            try await Task.sleep(for: .milliseconds(400))

            let recording = try await FilmRecording(window, to: folder.appending(path: name).appending(path: "\(scene.name).mp4"))
            try await Task.sleep(for: beat)
            for step in scene.steps.dropFirst() {
                stage.content = step
                try await Task.sleep(for: beat)
            }
            try await recording.stop()
            window.orderOut(nil)
            print(recording.file.path(percentEncoded: false))
        }
    }
}
