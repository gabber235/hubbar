import Foundation
import HubbarProgram
import HubbarUI

public extension Sample {
    static let machinesProgram = ProgramText(name: "machines", text: Library.examples["machines"] ?? "")

    /// Twenty minutes of three machines: one is busy, one slowly fills its memory, one stops
    /// answering for a while. Made with sums alone, so every picture of it is the same.
    static let machinesRecording = Recording(moments: (0 ... 120).map { step in
        let wave = Double(step)
        var machines: [String: JSON] = [
            "atlas": machine(cpu: 34 + 22 * sin(wave / 5), memory: 52 + 6 * sin(wave / 9), disk: 61, gpu: 30 + 24 * sin(wave / 7)),
            "forge": machine(cpu: 58 + 30 * sin(wave / 3), memory: min(93, 40 + wave / 2), disk: 78, gpu: 12),
            "vault": machine(cpu: 7 + 3 * sin(wave / 4), memory: 31, disk: 88),
        ]
        if (60 ..< 70).contains(step) { machines["atlas"] = .object(["$failed": .text("timed out")]) }
        return Moment(at: now.timeIntervalSince1970 - 1200 + wave * 10, replies: ["machines": .object(machines)])
    })

    private static func machine(cpu: Double, memory: Double, disk: Double, gpu: Double? = nil) -> JSON {
        .object([
            "cpu_percent": .number(cpu.rounded()),
            "memory_used_bytes": .number(memory.rounded()),
            "memory_total_bytes": .number(100),
            "disks": .list([.object(["mount_point": .text("/"), "total_bytes": .number(100), "available_bytes": .number(100 - disk)])]),
            "gpus": .list(gpu.map { [.object(["name": .text("Studio graphics"), "percent": .number($0.rounded())])] } ?? []),
        ])
    }

    /// The programs window over the machines, and one program that does not build. Adjusting and
    /// undoing change only what this model holds.
    @MainActor static func programsModel(connections: ConnectionsModel? = nil) throws -> ProgramsModel {
        let store = try SampleStore(machinesProgram)
        let run = try Simulation(usageProgram.compile(), usageRecording(used: 82))
        let usage = ProgramShown(name: "usage", program: usageProgram, graph: run.graph, frame: run.steps.last?.frame, problem: nil)
        return ProgramsModel(ProgramsActions(
            programs: { [store.shown, usage, ProgramShown(name: "weather", program: nil, graph: nil, frame: nil, problem: "weather line 3: there is no \"temprature\"")] },
            past: { _ in
                // The app writes down each time its program woke itself too.
                var recording = try Recording(moments: Simulation(store.current.compile(), machinesRecording).steps.map(\.moment))
                recording.start = .init(program: store.current, state: RuntimeState())
                return try Simulation.past([recording], most: 100)
            },
            press: { _, _ in },
            adjust: { _, knob, value in
                let program = store.current
                try store.add(ProgramText(name: program.name, text: program.setting(knob, to: value)))
            },
            undo: { _ in store.undo() }
        ), connections: connections)
    }
}

public extension ProgramsModel {
    /// Clicks the first part of a surface that says this.
    func pick(_ surface: String, saying words: String) {
        func find(_ view: HubbarProgram.View) -> [Int]? {
            if view.inside.isEmpty { return view.spoken == words ? [] : nil }
            return view.inside.enumerated().lazy.compactMap { index, part in find(part).map { [index] + $0 } }.first
        }
        if let part = frame?[surface].flatMap(find) { pick(surface, part) }
    }
}

/// The versions of a program, each worked out over the sample once.
@MainActor @Observable
private final class SampleStore {
    private var versions: [(program: ProgramText, shown: ProgramShown)] = []
    var current: ProgramText { versions[versions.count - 1].program }
    var shown: ProgramShown { versions[versions.count - 1].shown }

    init(_ program: ProgramText) throws { try add(program) }

    func add(_ program: ProgramText) throws {
        let run = try Simulation(program.compile(), Sample.machinesRecording)
        versions.append((program, ProgramShown(name: program.name, program: program, graph: run.graph, frame: run.steps.last?.frame, problem: nil)))
    }

    func undo() { if versions.count > 1 { versions.removeLast() } }
}
