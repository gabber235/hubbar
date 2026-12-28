// Films a program while its data changes, each state held long enough to read. Drawn off screen, so it
// opens no window and needs no permission.

import AppKit
import HubbarProgram
import HubbarSample
import HubbarStage
import HubbarUI
import SwiftUI

/// Films every scene in light and dark into `folder`.
func filmMotion(to folder: URL) async throws {
    for (theme, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
        try await filmMachines(scheme, to: folder.appending(path: "\(theme)/program.mp4"))
    }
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
