import Foundation
@testable import HubbarProgram

func compile(_ text: String) throws -> Graph { try ProgramText(name: "test", text: text).compile() }

/// Why a text is not a program.
func problem(_ text: String) -> String? {
    do {
        _ = try compile(text)
        return nil
    } catch { return String(describing: error) }
}

func simulate(_ text: String, _ recording: String) throws -> Simulation { try Simulation(compile(text), Recording(recording)) }

/// What a surface showed at each recorded moment, in words.
func shown(_ text: String, _ recording: String, on surface: String = "bar.x") throws -> [String] {
    try simulate(text, recording).steps.filter(\.isRecorded).map { $0.frame[surface]?.description ?? "none" }
}

extension Simulation {
    func reading(_ name: String, _ path: String..., at step: String = "end") throws -> Reading {
        try self.step(at: step).frame[graph.find(name), path]
    }
}

/// What a hubbar-node says, with only what programs read.
func machine(cpu: Double = 10, memory: Double, disk: Double = 50) -> JSON {
    .object([
        "cpu_percent": .number(cpu),
        "memory_used_bytes": .number(memory),
        "memory_total_bytes": .number(100),
        "disks": .list([.object(["mount_point": .text("/"), "total_bytes": .number(100), "available_bytes": .number(100 - disk)])]),
    ])
}

let machinesProgram = ProgramText(name: "machines", text: Library.examples["machines"] ?? "")
