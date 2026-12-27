import AppKit
import HubbarHost
import HubbarProgram
import HubbarUI
import SwiftUI

/// The one window that looks into the programs that run. It reads what runs already and what was
/// recorded, so opening it asks nothing of the network.
@MainActor
final class ProgramsWindow {
    /// How far back the time slider goes, in moments at which something changed.
    private nonisolated static let mostMoments = 500

    private let model: ProgramsModel
    private var window: NSWindow?

    init(host: ProgramHost, store: ProgramStore = ProgramStore()) {
        model = ProgramsModel(ProgramsActions(
            programs: {
                Set(host.runners.keys).union(host.problems.keys).sorted().map { name in
                    let runner = host.runners[name]
                    return ProgramShown(name: name, program: runner?.program, graph: runner?.graph, frame: runner?.frame, problem: host.problems[name] ?? runner?.problem ?? runner?.unrecorded)
                }
            },
            past: { name in try await Self.past(of: store.recorder(name)) },
            press: { name, button in host.runners[name]?.press(button) },
            adjust: { name, knob, value in
                guard let program = host.runners[name]?.program else { return }
                let text = try program.setting(knob, to: value)
                _ = try ProgramText(name: name, text: text, libraries: program.libraries).compile()
                try store.apply(text, to: name, base: ProgramStore.version(program.text))
                host.look()
            },
            undo: { name in
                _ = try store.undo(name)
                host.look()
            }
        ))
    }

    private nonisolated static func past(of recorder: Recorder) async throws -> [Simulation.Past] {
        try Simulation.past(recorder.history(), most: mostMoments)
    }

    func show(_ program: String? = nil) {
        if let program { model.chosen = program }
        let window = window ?? make()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func make() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: ProgramsView(model)))
        window.title = "hubbar"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 1320, height: 800))
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
