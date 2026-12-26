import Foundation

/// The names from the outermost list inwards that say which entry something is about. Empty for
/// what is worked out once.
public typealias EntryPath = [String]

/// Everything a program carries from one moment to the next, enough to go on from.
public struct RuntimeState: Codable, Sendable, Equatable {
    struct Latest: Codable, Sendable, Equatable {
        var reply: JSON?
        var problem: String?
        var repliedAt: Double?
    }

    enum Kept: Codable, Sendable, Equatable {
        case number(Double), text(String), flag(Bool)

        init?(_ value: Value) {
            switch value {
            case let .number(number): self = .number(number)
            case let .text(text): self = .text(text)
            case let .flag(flag): self = .flag(flag)
            default: return nil
            }
        }

        var value: Value {
            switch self {
            case let .number(number): .number(number)
            case let .text(text): .text(text)
            case let .flag(flag): .flag(flag)
            }
        }
    }

    /// A request a press made, and what came of it so far.
    struct Asked: Codable, Sendable, Equatable {
        let id: Int
        var reply: JSON?
        var problem: String?

        var isWaiting: Bool { reply == nil && problem == nil }
    }

    public internal(set) var at: Double?
    var latest: [String: Latest] = [:]
    var slots: [String: [EntryPath: Kept]] = [:]
    var histories: [String: [EntryPath: [Sample]]] = [:]
    /// What could be pressed, per surface of the last moment.
    var buttons: [View.Button] = []
    /// The last request of each button, by its press and what it is about.
    var asked: [EntryPath: Asked] = [:]
    var lastRequest = 0
    /// The messages that were told and are still due.
    var told: Set<String> = []
    public internal(set) var zone: String?
    /// The items whose menu is open, as far as the program looks at that.
    public internal(set) var open: Set<String>?

    public init() {}

    /// The latest reply of a source.
    public func reply(of source: String) -> JSON? { latest[source]?.reply }

    /// The requests nothing came of yet.
    public var waiting: [Int] { asked.values.filter(\.isWaiting).map(\.id).sorted() }

    static func key(_ press: String, _ about: String?) -> EntryPath { [press] + (about.map { [$0] } ?? []) }
}

/// Everything a program held at one moment, enough to draw and explain it afterwards. Reading or
/// drawing a frame can't change the runtime, since a frame has no way back to it.
public struct Frame: Hashable, Sendable {
    enum Cell: Hashable, Sendable {
        case one(Reading)
        case each([EntryPath: Reading])
    }

    /// A request to carry out, under the number its result comes back with.
    public struct Asking: Hashable, Sendable {
        public let id: Int
        public let request: Request
    }

    /// A message that is due and was not told yet.
    public struct Notice: Hashable, Sendable {
        public let name: String
        public let title: String
        public let body: String
    }

    public let at: Double
    let cells: [Cell]
    let outputs: [String: NodeID]
    /// Why the press of this moment did nothing, when it did not count.
    public let refused: String?
    /// What the press of this moment asks to have done. The runtime does none of it.
    public let asking: Asking?
    /// What to tell the person now. The runtime tells nobody.
    public let notices: [Notice]
    /// When each source last replied, to tell how old what it gave is.
    let replied: [String: Double]

    subscript(id: NodeID, path: EntryPath = []) -> Reading { cells[id].reading(at: path) }

    /// The entries a node was worked out for, or nil when it was worked out once.
    func paths(of id: NodeID) -> [EntryPath]? {
        if case let .each(readings) = cells[id] { return readings.keys.sorted { $0.lexicographicallyPrecedes($1) } }
        return nil
    }

    /// What a surface shows, or the problem in its place. Nil for one that only tells.
    public subscript(surface: String) -> View? {
        guard !surface.hasPrefix(Surface.notify) else { return nil }
        return outputs[surface].map { id in
            switch self[id] {
            case let .known(.view(view)): view
            case let reading: .trouble(reading.description)
            }
        }
    }

    /// A surface as text, whatever it holds.
    public func words(for surface: String) -> String { self[surface]?.description ?? outputs[surface].map { self[$0].description } ?? "" }
}

extension Frame.Cell {
    /// The reading for an entry, or for the entry around it when this is worked out further out.
    func reading(at path: EntryPath) -> Reading {
        switch self {
        case let .one(reading): return reading
        case let .each(readings):
            if let reading = readings[path] { return reading }
            var path = path
            while path.popLast() != nil { if let reading = readings[path] { return reading } }
            return .missing("there is no such entry")
        }
    }
}

/// Runs a program over moments. It has no clock and asks for nothing itself: the same moments give
/// the same frames. It is a value, so a copy is a checkpoint to go on from.
public struct Runtime: Sendable {
    /// More entries than this in one list is a problem to tell, not work to do.
    static let mostEntries = 500
    /// The same for all entries of a list inside others together.
    static let mostPaths = 6000

    public let graph: Graph
    public private(set) var state: RuntimeState
    /// What the moment before worked out, to only work out again what can have changed. It is no
    /// part of the state: without it everything is worked out, and comes out the same.
    private var before: Evaluation.Before?

    /// Goes on from `state`, which can come from an earlier version of the program: what a slot or
    /// history of the same name, kind and place holds stays, and the rest starts anew.
    public init(_ graph: Graph, from state: RuntimeState = RuntimeState()) {
        self.graph = graph
        self.state = state
        var slots: [String: [EntryPath: RuntimeState.Kept]] = [:]
        var histories: [String: [EntryPath: [Sample]]] = [:]
        for node in graph.nodes {
            let depth = graph.depth(node.each)
            switch node.operation {
            case let .previous(slot):
                slots[slot] = state.slots[slot]?.filter { $0.key.count == depth && $0.value.value.kind == node.kind }
            case let .history(name, _, _, _):
                histories[name] = state.histories[name]?.filter { $0.key.count == depth }
            default: break
            }
        }
        self.state.slots = slots
        self.state.histories = histories
        self.state.latest = state.latest.filter { graph.sources[$0.key] != nil }
        self.state.told = state.told.filter { graph.outputs[$0] != nil }
        self.state.asked = state.asked.filter { asked in asked.key.first.map { graph.asking[$0] != nil } == true }
    }

    /// The slots and histories of `state` that `graph` has no use for.
    public static func forgotten(from state: RuntimeState, by graph: Graph) -> [String] {
        let kept = Runtime(graph, from: state).state
        func lost<Kept>(_ old: [String: [EntryPath: Kept]], _ new: [String: [EntryPath: Kept]]) -> [String] {
            old.filter { !$0.value.isEmpty && (new[$0.key]?.count ?? 0) < $0.value.count }.map(\.key)
        }
        return (lost(state.slots, kept.slots) + lost(state.histories, kept.histories)).sorted()
    }

    public static func replay(_ graph: Graph, _ moments: [Moment], from state: RuntimeState = RuntimeState()) throws -> [Frame] {
        var runtime = Runtime(graph, from: state)
        return try moments.map { try runtime.advance(to: $0) }
    }

    /// When the managed time next changes, so when something can happen without a reply or a press.
    /// Nil for a program that doesn't look at the time.
    public func nextTick(after time: Double) -> Double? {
        graph.ticks.map { ((time / $0).rounded(.down) + 1) * $0 }.min()
    }

    public mutating func advance(to written: Moment) throws -> Frame {
        let moment = written.whole(after: state)
        guard moment.at.isFinite, moment.at >= state.at ?? -.infinity else { throw ProgramError("time went back from \(plain(state.at ?? 0)) to \(plain(moment.at))") }
        guard moment.press == nil || (moment.replies.isEmpty && moment.failures.isEmpty && moment.results.isEmpty) else { throw ProgramError("a press has its own moment, so it is clear what came first") }
        var next = state
        next.at = moment.at
        for (source, reply) in moment.replies {
            if case let .failed(problem) = reply { next.latest[source, default: .init()].problem = problem } else { next.latest[source] = .init(reply: reply, repliedAt: moment.at) }
        }
        for (source, problem) in moment.failures { next.latest[source, default: .init()].problem = problem }
        if let zone = moment.zone, zone != state.zone {
            guard TimeZone(identifier: zone) != nil else { throw ProgramError("there is no time zone \"\(zone)\"") }
            next.zone = zone
            // Any clock time can read differently now.
            before = nil
        }
        if let open = moment.open { next.open = open }
        for result in moment.results {
            guard let key = next.asked.first(where: { $0.value.id == result.id })?.key else { continue }
            let isDeclined = result.reply == nil && result.problem == nil
            next.asked[key] = isDeclined ? nil : .init(id: result.id, reply: result.reply, problem: result.problem)
        }

        // A press counts only for a button of the frame before, which is what a person saw.
        let pressable = moment.press.map { press in state.buttons.filter { $0.press == press.button && $0.about == press.about } } ?? []
        var button = pressable.first
        var refused = moment.press.flatMap { press in button == nil ? "no \"\(press.button)\"\(press.about.map { " for \($0)" } ?? "") was on screen" : nil }
        // Which of them the person meant is a guess, and the wrong one would be done.
        if let press = moment.press, Set(pressable.map(\.asks)).count > 1 { (button, refused) = (nil, "several buttons \"\(press.button)\" ask for different things. Tell them apart with about:") }
        var asking: Frame.Asking?
        if let pressed = button, let request = pressed.asks {
            let key = RuntimeState.key(pressed.press, pressed.about)
            if next.asked[key]?.isWaiting == true {
                (button, refused) = (nil, "\(request.action) is still being done")
            } else {
                next.lastRequest += 1
                next.asked[key] = .init(id: next.lastRequest)
                asking = Frame.Asking(id: next.lastRequest, request: request)
            }
        }

        var work = Evaluation(graph: graph, state: next, moment: moment, press: button, before: before)
        try work.run()

        let moved = remember(work, in: &next)
        let notices = tell(work, &next)
        let frame = Frame(at: moment.at, cells: work.cells, outputs: graph.outputs, refused: refused, asking: asking, notices: notices, replied: next.latest.compactMapValues(\.repliedAt))
        if before == nil || graph.outputs.values.contains(where: work.hasChanged) { next.buttons = graph.surfaces.flatMap { frame[$0]?.buttons ?? [] } }
        before = work.before(moved: moved)
        state = next
        return frame
    }

    /// Everything kept moves together, after the whole moment is worked out. A slot whose next value
    /// is not known keeps what it had. What was kept for an entry goes when its list comes without
    /// it; a list that can't be read says nothing about who left. Gives the slots that changed.
    private func remember(_ work: Evaluation, in state: inout RuntimeState) -> Set<String> {
        var moved: Set<String> = []
        for (name, slot) in graph.slots where work.hasChanged(slot.next) || work.hasChanged(listsAround: slot.each) {
            var after = state.slots[name]?.filter { !work.left($0.key, slot.each) } ?? [:]
            for path in work.paths(slot.each) {
                if let kept = work.cells[slot.next].reading(at: path).value.flatMap(RuntimeState.Kept.init) { after[path] = kept }
            }
            guard after != state.slots[name] else { continue }
            state.slots[name] = after
            moved.insert(name)
        }
        for (name, id) in graph.histories where work.hasChanged(id) || work.hasChanged(listsAround: graph.nodes[id].each) {
            let each = graph.nodes[id].each
            var after = state.histories[name]?.filter { !work.left($0.key, each) } ?? [:]
            for path in work.paths(each) {
                if case let .known(.series(samples)) = work.cells[id].reading(at: path) { after[path] = samples }
            }
            state.histories[name] = after
        }
        // Like all that is kept for an entry. What is still being done stays until it is answered.
        for (key, asked) in state.asked where key.count == 2 && !asked.isWaiting {
            if graph.asking[key[0]]?.contains(where: { work.lost(key[1], from: $0) }) == true { state.asked[key] = nil }
        }
        return moved
    }

    /// A message is told once, when it becomes due, and again only after it was not due in between.
    /// One that can't be worked out changes nothing.
    private func tell(_ work: Evaluation, _ state: inout RuntimeState) -> [Frame.Notice] {
        var notices: [Frame.Notice] = []
        for name in graph.surfaces where name.hasPrefix(Surface.notify) {
            guard let id = graph.outputs[name], case let .known(.message(message)) = work.cells[id].reading(at: []) else { continue }
            if !message.isDue { state.told.remove(name) } else if state.told.insert(name).inserted {
                notices.append(.init(name: String(name.dropFirst(Surface.notify.count)), title: message.title, body: message.body))
            }
        }
        return notices
    }
}
