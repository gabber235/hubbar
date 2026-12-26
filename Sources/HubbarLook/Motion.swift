// Films the menu, the pop-up and a program while their data changes, each state held long enough to
// read. Drawn off screen, so it opens no window and needs no permission.

import AppKit
import HubbarProgram
import HubbarSample
import HubbarStage
import HubbarUI
import SwiftUI

/// The menu and the pop-up from on track, busier and busier until the budget runs out, then back
/// as after a quiet spell.
private let steps = [
    Sample.live,
    Sample.later(used: 9, spare: 30, chance: 0.14, hours: [5]),
    Sample.later(used: 16, spare: 17, chance: 0.32, hours: [5, 9]),
    Sample.later(used: 27, spare: 0, chance: 0.7, runsOut: Sample.now.addingTimeInterval(2 * 86_400 + 49_200), hours: [5, 9, 14]),
    Sample.live,
]

/// Films every scene in light and dark into `folder`.
func filmMotion(to folder: URL) async throws {
    for (theme, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
        let themed = folder.appending(path: theme)
        try await film(steps.map { AnyView(MenuView(content: $0)) }, scheme, to: themed.appending(path: "menu.mp4"))
        try await film(steps.map { AnyView(HoverView(content: $0, pool: Sample.pools[0])) }, scheme, to: themed.appending(path: "hover.mp4"))
        try await filmMachines(scheme, to: themed.appending(path: "program.mp4"))
    }
}

private func film(_ views: [AnyView], _ scheme: ColorScheme, to file: URL) async throws {
    let views = views.map { AnyView($0.pinnedToSample().background(Color(nsColor: .windowBackgroundColor))) }
    // The largest size any step takes: a film can't change size.
    let size = views.reduce(CGSize.zero) { size, view in
        let fitting = NSHostingView(rootView: view).fittingSize
        return CGSize(width: max(size.width, fitting.width), height: max(size.height, fitting.height))
    }
    let film = try PictureFilm(to: file, size: CGSize(width: size.width * 2, height: size.height * 2))
    for view in views {
        try await film.show(Screen(view.frame(maxHeight: .infinity, alignment: .top), size: size, dark: scheme == .dark).picture(), for: 2)
    }
    try await film.finish()
    print(file.path(percentEncoded: false))
}

/// The machines example over its sample: the menu bar and the menu under it, minute by minute.
private func filmMachines(_ scheme: ColorScheme, to file: URL) async throws {
    let run = try Simulation(Sample.machinesProgram.compile(), Sample.machinesRecording)
    let moments = run.steps.filter(\.isRecorded)
    let shown = stride(from: 0, to: moments.count, by: 6).map { step in
        let frame = moments[step].frame
        return (minute: step / 6, surfaces: Dictionary(uniqueKeysWithValues: run.graph.surfaces.compactMap { name in frame[name].map { (name, $0) } }))
    }
    let size = ProgramPicture.size(shown.map(\.surfaces))
    let film = try PictureFilm(to: file, size: CGSize(width: size.width * 2, height: size.height * 2))
    for step in shown {
        guard let png = ProgramPicture.png(step.surfaces, caption: "minute \(step.minute)", scheme, size: size) else { throw StageError("a picture came out empty") }
        try await film.show(png, for: 0.7)
    }
    try await film.finish()
    print(file.path(percentEncoded: false))
}
