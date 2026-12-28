import HubbarProgram
import HubbarSample
import HubbarUI
import SwiftUI

/// The programs window, and what a program shows in the menu bar and under it.
let programStills: [Still] = [
    Still("programs-window") { window() },
    Still("programs-why") { window { $0.look() } },
    Still("programs-code") { window { $0.look(); $0.follow("enough") } },
    Still("programs-hover") { window { $0.look(); $0.follow("enough"); $0.rest(on: "free") } },
    Still("programs-function") { window { $0.chosen = "machines"; $0.read() } },
    Still("programs-broken") { window { $0.chosen = "weather" } },
    Still("connections") { connections { _ in } },
    Still("connections-waiting") { connections(waits: true) { _ in } },
    Still("connections-open") { connections { $0.show("source:machines") } },
    Still("connections-budgets") { connections { $0.show("source:hub") } },
    Still("connections-add") { connections { $0.add("cliProxy") } },
    Still("program-menu") { ProgramMenu(end?["menu.machines"]) },
    Still("program-menu-buttons") { ProgramMenu(end?["menu.machines"], controls: idle) },
    // Taller than the room there is: what it shows scrolls over buttons that stay.
    Still("program-menu-tall") { ProgramMenu(end?["menu.machines"], controls: idle, tallest: 260) },
    Still("program-usage") { ProgramMenu(last(Sample.usageProgram, Sample.usageRecording())?["menu.usage"]) },
    Still("program-usage-tight") { ProgramMenu(last(Sample.usageProgram, Sample.usageRecording(used: 82, short: 95))?["menu.usage"]) },
    Still("program-drawing") { ProgramMenu(last(ProgramText(name: "boats", text: boats.program), (try? Recording(boats.recording)) ?? Recording(moments: []))?["bar.boats"]) },
    Still("program-machines") { ProgramMenu(last(Sample.developmentProgram, Sample.developmentRecording(page: "machines"))?["menu.development"]) },
    Still("program-github") { ProgramMenu(last(Sample.developmentProgram, Sample.developmentRecording(page: "github"))?["menu.development"]) },
    Still("program-cluster") { ProgramMenu(last(Sample.developmentProgram, Sample.developmentRecording(page: "cluster"))?["menu.development"]) },
]

/// The lesson that draws a shape of its own.
private let boats = Lesson.all.first { $0.program.contains("drawing(") } ?? Lesson.all[0]

private let idle = ProgramMenu.Controls(lookInto: {}, refresh: {}, quit: {}, close: {})

private func last(_ program: ProgramText, _ recording: Recording) -> Frame? { try? Simulation(program.compile(), recording).steps.last?.frame }

private let end: Frame? = try? Simulation(Sample.machinesProgram.compile(), Sample.machinesRecording).steps.last?.frame

private extension ProgramsModel {
    /// The headline of the usage menu.
    func look() {
        chosen = "usage"
        guard let headline = frame?["menu.usage"].flatMap(Self.title) else { return }
        pick("menu.usage", saying: headline)
    }

    func follow(_ name: String) { if let mark = shown?.graph?.code.first(where: { $0.name == name && $0.kind == .used }) { follow(mark, trail.last?.entry ?? []) } }

    func rest(on name: String) { if let mark = shown?.graph?.code.last(where: { $0.name == name && $0.kind == .used }) { pointer.show(mark, at: CGPoint(x: 260, y: 300)) } }

    private static func title(_ view: HubbarProgram.View) -> String? {
        if case let .label(text, style, _) = view, style == .title || style == .number { return text }
        return view.inside.lazy.compactMap(title).first
    }
}

private func connections(waits: Bool = false, _ prepare: (ConnectionsModel) -> Void) -> AnyView {
    let connections = Sample.connectionsModel(waits: waits)
    guard let model = try? Sample.programsModel(connections: connections) else { return AnyView(Text("The sample doesn't build")) }
    model.isConnecting = true
    prepare(connections)
    return AnyView(ProgramsView(model).frame(width: 1320, height: 800))
}

private func window(_ prepare: (ProgramsModel) -> Void = { _ in }) -> AnyView {
    guard let model = try? Sample.programsModel(connections: Sample.connectionsModel()) else { return AnyView(Text("The sample doesn't build")) }
    prepare(model)
    return AnyView(ProgramsView(model).frame(width: 1320, height: 800))
}
