// Films the views while their data changes, so the motion (numbers rolling, meters and bars
// sliding, colors turning) can be watched, not only the still result.

import AppKit
import HubbarSample
import HubbarStage
import HubbarUI
import SwiftUI

/// A view to record, and the data it steps through: one step every `beat`.
struct Scene {
    let name: String
    let steps: [MenuContent]
    let view: (MenuContent) -> AnyView
}

/// Holds the content a scene shows, so stepping it animates the view the way a live refresh does.
@Observable
final class Stage {
    var content: MenuContent
    init(_ content: MenuContent) { self.content = content }
}

private struct StageView: View {
    let stage: Stage
    let view: (MenuContent) -> AnyView
    var body: some View { view(stage.content) }
}

/// The menu and the pop-up from on track, busier and busier until the budget runs out, then back
/// as after a quiet spell.
private let scenes: [Scene] = {
    let steps = [
        Sample.live,
        Sample.later(used: 9, spare: 30, chance: 0.14, hours: [5]),
        Sample.later(used: 16, spare: 17, chance: 0.32, hours: [5, 9]),
        Sample.later(used: 27, spare: 0, chance: 0.7, runsOut: Sample.now.addingTimeInterval(2 * 86_400 + 49_200), hours: [5, 9, 14]),
        Sample.live,
    ]
    return [
        Scene(name: "menu", steps: steps) { AnyView(MenuView(content: $0)) },
        Scene(name: "hover", steps: steps) { AnyView(HoverView(content: $0, pool: Sample.pools[0])) },
    ]
}()

/// Films every scene in light and dark into `folder`.
func filmMotion(to folder: URL, beat: Duration = .seconds(2)) async throws {
    func environment(_ view: AnyView) -> AnyView {
        AnyView(view.pinnedToSample().background(Color(nsColor: .windowBackgroundColor)))
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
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

            let window = QuietWindow(content: host)
            window.showBehindEverything()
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
