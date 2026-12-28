import Foundation
import HubbarProgram
import Observation

/// A program as the window shows it.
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

/// What the window can ask for. It changes a program only by adjusting one written value, and taking
/// that back.
@MainActor
public struct ProgramsActions {
    let programs: () -> [ProgramShown]
    /// The moments to look back through, the newest last.
    let past: (String) async throws -> [Simulation.Past]
    let press: (_ program: String, _ button: HubbarProgram.View.Button) -> Void
    let adjust: (_ program: String, _ knob: String, _ value: String) throws -> Void
    let undo: (String) throws -> Void

    public init(programs: @escaping () -> [ProgramShown], past: @escaping (String) async throws -> [Simulation.Past], press: @escaping (_ program: String, _ button: HubbarProgram.View.Button) -> Void, adjust: @escaping (_ program: String, _ knob: String, _ value: String) throws -> Void, undo: @escaping (String) throws -> Void) {
        self.programs = programs
        self.past = past
        self.press = press
        self.adjust = adjust
        self.undo = undo
    }
}

/// What the person is looking at: a part of a menu, and from there the way down through the code.
@MainActor @Observable
public final class ProgramsModel {
    /// A place someone went to. It is kept by where it is and not by its value's number, which
    /// changes with the program.
    public struct Stop: Hashable {
        enum Origin: Hashable {
            /// A part of what a surface shows, as `Drawn` counts them.
            case part(String, [Int])
            case word(CodeMark)
            /// The program from its top.
            case program
        }

        public let title: String
        let origin: Origin
        /// The entry of a list it is about.
        public let entry: EntryPath
    }

    @ObservationIgnored private let actions: ProgramsActions
    /// What the pointer rests on in the code.
    public let pointer = CodePointer()
    public var chosen: String? { didSet { isConnecting = false; if chosen != oldValue { reset() } } }
    /// What programs read, on a page of its own beside them.
    public let connections: ConnectionsModel?
    public var isConnecting = false
    /// Where the person went, the last one shown.
    public private(set) var trail: [Stop] = []
    /// The moments of the past, once asked for, and which of them is shown.
    public private(set) var past: [Simulation.Past] = []
    public var place = 0
    public private(set) var isLoading = false
    public private(set) var problem: String?
    /// How many adjustments made here can be taken back.
    public private(set) var adjusted = 0

    /// The keys that work in any app.
    let shortcuts: AnywhereShortcuts?

    public init(_ actions: ProgramsActions, connections: ConnectionsModel? = nil, shortcuts: AnywhereShortcuts? = nil) {
        self.actions = actions
        self.shortcuts = shortcuts
        self.connections = connections
    }

    /// The programs that ask for one of these.
    func users(of names: [String]) -> [String] { programs.filter { program in names.contains { program.graph?.sources[$0] != nil } }.map(\.name) }

    /// Opens what a word like `source("weather")` reads.
    public func connect(_ mark: CodeMark) {
        guard let name = shown?.graph?.connection(of: mark), connections?.show(named: name) == true else { return }
        isConnecting = true
    }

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

    /// Whether the code is shown, and not why.
    var isReading: Bool { trail.last.map { if case .part = $0.origin { false } else { true } } ?? false }

    // MARK: Going somewhere

    /// Looks into a part of what a surface shows.
    public func pick(_ surface: String, _ part: [Int]) {
        guard let shown, let graph = shown.graph, let frame = shown.frame, let drawn = graph.drawn(surface, in: frame)?[part] else { return }
        let reading = graph.because(drawn.node, drawn.path, in: frame).reading
        trail = [Stop(title: reading.short, origin: .part(surface, part), entry: drawn.path)]
    }

    /// Goes to where a value got its name, or else to where it is worked out.
    public func open(_ node: NodeID, _ entry: EntryPath) {
        guard let graph = shown?.graph, let mark = graph.written(node) ?? graph.mark(of: node) else { return }
        go(to: mark, entry)
    }

    /// Goes to where a word got what it stands for.
    public func follow(_ mark: CodeMark, _ entry: EntryPath) {
        guard let next = shown?.graph?.origin(of: mark) else { return }
        go(to: next, entry)
    }

    func show(_ mark: CodeMark, _ entry: EntryPath) { go(to: mark, entry) }

    public func read() { trail.append(Stop(title: "The program", origin: .program, entry: trail.last?.entry ?? [])) }

    /// Tells about another entry of the list, from the same place.
    public func look(at entry: EntryPath) {
        guard let last = trail.popLast() else { return }
        trail.append(Stop(title: last.title, origin: last.origin, entry: entry))
    }

    /// Goes back to a place on the way.
    public func back(to index: Int) { trail = Array(trail.prefix(index + 1)) }

    public func back() { if !trail.isEmpty { trail.removeLast() } }

    private func go(to mark: CodeMark, _ entry: EntryPath) {
        let stop = Stop(title: mark.name, origin: .word(mark), entry: entry)
        if trail.last != stop { trail.append(stop) }
    }

    /// The value a stop is about, in the program as it is shown now.
    func value(at stop: Stop) -> (node: NodeID, entry: EntryPath)? {
        guard let shown, let graph = shown.graph, let frame = shown.frame else { return nil }
        switch stop.origin {
        case let .part(surface, part): return graph.drawn(surface, in: frame)?[part].map { ($0.node, $0.path) }
        case let .word(mark): return graph.now(mark)?.node.map { ($0, stop.entry) }
        case .program: return nil
        }
    }

    public func press(_ button: HubbarProgram.View.Button) {
        guard let name = program?.name, !isLookingBack, button.asks == nil else { return }
        actions.press(name, button)
    }

    // MARK: The past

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

    // MARK: Adjusting

    public func adjust(_ knob: Knob, to value: String) {
        guard let name = program?.name, value != knob.value else { return }
        attempt {
            try actions.adjust(name, knob.id, value)
            adjusted += 1
        }
    }

    public func undo() {
        guard let name = program?.name, adjusted > 0 else { return }
        attempt {
            try actions.undo(name)
            adjusted -= 1
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            problem = nil
            backToNow()
        } catch { problem = String(describing: error) }
    }

    private func reset() {
        (trail, problem, adjusted) = ([], nil, 0)
        backToNow()
    }
}

extension HubbarProgram.Graph {
    /// The same word in this version of the program: one that was adjusted moves the words after it.
    func now(_ mark: CodeMark) -> CodeMark? {
        let same = code.filter { $0.name == mark.name && $0.place.file == mark.place.file && $0.place.line == mark.place.line && $0.calls.count == mark.calls.count && $0.isDefined == mark.isDefined }
        return same.first { $0.place == mark.place && $0.calls == mark.calls } ?? same.first { $0.calls.map(\.line) == mark.calls.map(\.line) }
    }

    /// Where a word got what it stands for: what the caller wrote for what a function is handed, and
    /// otherwise where the name was given.
    func origin(of mark: CodeMark) -> CodeMark? {
        if let given = mark.given {
            let calls = Array(mark.calls.dropLast())
            // What was written there can be more than one word; then the line it is on is shown.
            return code.first { $0.place == given && $0.calls == calls } ?? CodeMark(place: given, name: mark.name, kind: .used, calls: calls, node: mark.node)
        }
        guard let definition = mark.definition else { return nil }
        if mark.kind == .function { return CodeMark(place: definition, name: mark.name, kind: .defined, calls: mark.calls + [mark.place], node: mark.node) }
        let there = code.filter { $0.place == definition && $0.isDefined }
        return there.first { $0.calls == mark.calls } ?? there.first
    }
}

extension CodeMark { var isDefined: Bool { kind == .defined } }

extension HubbarProgram.Reading {
    /// In a few words, for people.
    var short: String {
        switch self {
        case let .known(value): value.short
        case .missing: "nothing"
        case .failed: "failed"
        }
    }

    var isTrouble: Bool { if case .failed = self { true } else { false } }
}

private extension Value {
    var short: String {
        switch self {
        // Seconds since 1970, which no one counts anything else in.
        case let .number(number) where (1_400_000_000 ..< 2_600_000_000).contains(number):
            Date(timeIntervalSince1970: number).formatted(.dateTime.weekday().day().month().hour().minute())
        case let .number(number): number.formatted(.number.precision(.fractionLength(0 ... (abs(number) < 1 ? 2 : 1))))
        case let .text(text): text
        case let .flag(flag): flag ? "yes" : "no"
        case let .rows(rows): rows.count == 1 ? "1 row" : "\(rows.count) rows"
        case let .entries(entries): entries.count == 1 ? "1 entry" : "\(entries.count) entries"
        case let .series(samples): "\(samples.count) readings"
        case let .view(view): view.isHidden ? "hidden" : view.spoken.isEmpty ? "a picture" : view.spoken
        case .reply: "a reply"
        case let .message(message): message.title
        case let .request(request): request.action
        }
    }
}

extension Double {
    /// Seconds as people say them.
    var asAge: String { Duration.seconds(rounded()).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 1)) }
}

extension String {
    /// A name as an author writes it, for people to read.
    var asWords: String { replacing("_", with: " ") }
}
