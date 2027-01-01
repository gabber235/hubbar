import AppKit
import HubbarHost
import HubbarProgram
import HubbarUI
import SwiftUI

/// hubbar's one window, which looks into the programs that run and what they read. It reads what runs already and what was
/// recorded, so opening it asks nothing of the network.
@MainActor
final class ProgramsWindow: NSObject, NSWindowDelegate {
    /// How far back the time slider goes, in moments at which something changed.
    private nonisolated static let mostMoments = 500

    private let model: ProgramsModel
    private var window: NSWindow?

    init(host: ProgramHost, desk: ConnectionDesk, shortcuts: AnywhereShortcuts, store: ProgramStore) {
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
        ), connections: ConnectionsModel(ConnectionsActions(
            all: { desk.all }, problem: { desk.problem }, kinds: ConnectionDesk.kinds,
            look: { await desk.look() },
            save: { try await desk.save($0, $1, secrets: $2, by: .person) },
            add: { try await desk.add(.init(rawValue: $0), $1, secrets: $2, by: .person) },
            allow: { try await desk.allow($0, at: $1) },
            remove: { try await desk.remove($0) },
            turn: { try await desk.turn($0, on: $1) },
            read: { await desk.read($0) },
            budgets: { desk.budgets }, setBudgets: { try desk.setBudgets($0) }
        )), shortcuts: shortcuts)
        super.init()
    }

    /// Opens on what waits for the person.
    func showConnections() {
        model.isConnecting = true
        show()
    }

    private nonisolated static func past(of recorder: Recorder) async throws -> [Simulation.Past] {
        try Simulation.past(recorder.history(), most: mostMoments)
    }

    func show(_ program: String? = nil) {
        if let program { model.chosen = program }
        let window = window ?? make()
        self.window = window
        if window.contentViewController == nil {
            // A window takes the size of the views it gets, and this one keeps the size the person gave it.
            let frame = window.frame
            window.contentViewController = NSHostingController(rootView: ProgramsView(model))
            window.setFrame(frame, display: false)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// A closed window keeps its views, which would go on drawing every moment for nobody. Where the
    /// person was stays in the model.
    func windowWillClose(_ notification: Notification) { window?.contentViewController = nil }

    private func make() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = "hubbar"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }
}
