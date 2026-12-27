import HubbarProgram
import HubbarSample
import HubbarUI
import SwiftUI

/// The programs window, and what a program shows in the menu bar and under it.
let programStills: [Still] = [
    Still("programs-window") { window() },
    Still("programs-why") { window { $0.look(into: "shown") } },
    Still("programs-adjust") { window { $0.side = .adjust } },
    Still("programs-text") { window { $0.side = .text } },
    Still("programs-broken") { window { $0.chosen = "weather" } },
    Still("program-menu") { ProgramMenu(end?["menu.machines"]) },
    Still("program-usage") { ProgramMenu(last(Sample.usageProgram, Sample.usageRecording())?["menu.usage"]) },
    Still("program-usage-tight") { ProgramMenu(last(Sample.usageProgram, Sample.usageRecording(used: 82, short: 95))?["menu.usage"]) },
    Still("program-machines") { ProgramMenu(last(Sample.developmentProgram, Sample.developmentRecording(page: "machines"))?["menu.development"]) },
    Still("program-github") { ProgramMenu(last(Sample.developmentProgram, Sample.developmentRecording(page: "github"))?["menu.development"]) },
    Still("program-cluster") { ProgramMenu(last(Sample.developmentProgram, Sample.developmentRecording(page: "cluster"))?["menu.development"]) },
]

private func last(_ program: ProgramText, _ recording: Recording) -> Frame? { try? Simulation(program.compile(), recording).steps.last?.frame }

private let end: Frame? = try? Simulation(Sample.machinesProgram.compile(), Sample.machinesRecording).steps.last?.frame

private func window(_ prepare: (ProgramsModel) -> Void = { _ in }) -> AnyView {
    guard let model = try? Sample.programsModel() else { return AnyView(Text("The sample doesn't build")) }
    prepare(model)
    return AnyView(ProgramsView(model).frame(width: 1180, height: 740))
}
