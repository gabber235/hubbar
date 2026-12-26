import Foundation
import HubbarProgram
import Observation

/// A program as the programs window shows it.
public struct ProgramShown: Identifiable, Sendable {
    public let name: String
    public let program: ProgramText?
    public let graph: HubbarProgram.Graph?
    /// What it holds now; nil when it never ran.
    public let frame: Frame?
    public let problem: String?
    public var id: String { name }

    public init(name: String, program: ProgramText?, graph: HubbarProgram.Graph?, frame: Frame?, problem: String?) {
        self.name = name
        self.program = program
        self.graph = graph
        self.frame = frame
        self.problem = problem
    }
}

/// What the programs window can ask for. It changes a program only by adjusting one written value,
/// and taking that back.
@MainActor
public struct ProgramsActions {
    let programs: () -> [ProgramShown]
    /// The moments to look back through, the newest last.
    let past: (String) async throws -> [Simulation.Past]
    let adjust: (_ program: String, _ knob: String, _ value: String) throws -> Void
    let undo: (String) throws -> Void

    public init(programs: @escaping () -> [ProgramShown], past: @escaping (String) async throws -> [Simulation.Past], adjust: @escaping (_ program: String, _ knob: String, _ value: String) throws -> Void, undo: @escaping (String) throws -> Void) {
        self.programs = programs
        self.past = past
        self.adjust = adjust
        self.undo = undo
    }
}

/// What the person is looking at in the programs window.
@MainActor @Observable
public final class ProgramsModel {
    public enum Side: String, CaseIterable { case why = "Why", adjust = "Adjust", text = "Text" }

    @ObservationIgnored private let actions: ProgramsActions
    public var chosen: String? { didSet { if chosen != oldValue { reset() } } }
    public var side = Side.why
    /// The box of the map that is looked into. In another version of the program, the one that has
    /// its name: the numbers mean something else there.
    public var box: Int? {
        guard let looked, let graph = shown?.graph else { return nil }
        return graph.fingerprint == looked.graph ? looked.box.id : graph.map.boxes.first { $0.name == looked.box.name }?.id
    }
    private var looked: (box: ProgramMap.Box, graph: String)?
    /// The entry of it that is looked into.
    public private(set) var entry: EntryPath = []
    /// The moments of the past, once asked for, and which of them is shown.
    public private(set) var past: [Simulation.Past] = []
    public var place = 0
    public private(set) var isLoading = false
    public private(set) var problem: String?

    public init(_ actions: ProgramsActions) { self.actions = actions }

    public var programs: [ProgramShown] { actions.programs() }
    public var program: ProgramShown? { programs.first { $0.name == chosen } ?? programs.first }
    public var isLookingBack: Bool { !past.isEmpty }
    private var then: Simulation.Past? { past.indices.contains(place) ? past[place] : nil }
    public var step: Simulation.Step? { then?.step }
    /// The program that is shown, as it is now or as it was at the chosen moment. A frame only means
    /// something with the graph that made it, so they always come together.
    public var shown: ProgramShown? {
        guard let program, let then else { return program }
        return ProgramShown(name: program.name, program: then.program, graph: then.graph, frame: then.step.frame, problem: program.problem)
    }
    public var frame: Frame? { shown?.frame }

    public func look(into box: ProgramMap.Box, _ entry: EntryPath? = nil) {
        let entries = if let shown, let graph = shown.graph, let frame = shown.frame { graph.readings(of: box, in: frame).map(\.path) } else { [EntryPath]() }
        // The same entry as before, where the other box has it too.
        self.entry = entry ?? (entries.contains(self.entry) ? self.entry : entries.first ?? [])
        looked = shown?.graph.map { (box, $0.fingerprint) }
        side = .why
    }

    /// Looks into the box of a name, as pressing it on the map does.
    public func look(into name: String) {
        guard let box = shown?.graph?.map.boxes.first(where: { $0.name == name }) else { return }
        look(into: box)
    }

    public func lookBack() async {
        guard let name = program?.name, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let steps = try await actions.past(name)
            guard program?.name == name else { return }
            if steps.isEmpty { problem = "Nothing is recorded of this program yet." } else { (past, place, problem) = (steps, steps.count - 1, nil) }
        } catch { problem = String(describing: error) }
    }

    public func backToNow() { (past, place) = ([], 0) }

    public func adjust(_ knob: Knob, to value: String) {
        guard let name = program?.name, value != knob.value else { return }
        attempt { try actions.adjust(name, knob.id, value) }
    }

    public func undo() {
        guard let name = program?.name else { return }
        attempt { try actions.undo(name) }
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            problem = nil
            backToNow()
        } catch { problem = String(describing: error) }
    }

    private func reset() {
        (looked, entry, problem) = (nil, [], nil)
        backToNow()
    }
}
