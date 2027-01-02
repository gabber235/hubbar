/// What a surface shows, taken apart: which value drew each part. Its parts follow `View.inside`.
public struct Drawn: Hashable, Sendable {
    public let node: NodeID
    public let path: EntryPath
    public let inside: [Drawn]

    /// The part at `place`: which one inside this, then which one inside that. Nil once it is gone.
    public subscript(place: some Collection<Int>) -> Drawn? {
        guard let first = place.first else { return self }
        return inside.indices.contains(first) ? inside[first][place.dropFirst()] : nil
    }
}

/// Why a value is what it is, short enough to read at once: what the author wrote beside the cases
/// that apply, and the nearest values with a name that it is worked out from.
public struct Because: Hashable, Sendable {
    public struct Step: Hashable, Sendable {
        public let node: NodeID
        public let path: EntryPath
        public let name: String
        public let reading: Reading
    }

    public struct Rule: Hashable, Sendable {
        /// The choice it is a case of.
        public let node: NodeID
        public let words: String
    }

    public let reading: Reading
    public fileprivate(set) var rules: [Rule] = []
    public fileprivate(set) var steps: [Step] = []
}

public extension Graph {
    func drawn(_ surface: String, in frame: Frame) -> Drawn? { outputs[surface].map { drawn($0, [], in: frame) } }

    func because(_ node: NodeID, _ path: EntryPath, in frame: Frame) -> Because {
        var seeking = Seeking(graph: self, frame: frame, found: Because(reading: frame[node, own(path, node)]))
        seeking.look(node, path, isStart: true)
        return seeking.found
    }

    /// What people read for a node: its name without the functions it is in.
    func title(_ node: NodeID) -> String? {
        if let name = names[node] { return name.split(separator: ".").last.map(String.init) }
        return switch nodes[node].operation {
        case let .source(name, _), let .previous(name): name
        case let .read(path, _): path.split(separator: ".").last.map(String.init)
        case let .pick(field), let .at(field): field
        default: nil
        }
    }

    /// How long ago the source behind a node replied, in seconds. Nil for anything else.
    func age(_ node: NodeID, in frame: Frame) -> Double? {
        guard case let .source(name, _) = nodes[node].operation else { return nil }
        return frame.replied[name].map { frame.at - $0 }
    }
}

extension Graph {
    /// The part of an entry's path that a node is worked out for.
    func own(_ path: EntryPath, _ node: NodeID) -> EntryPath { Array(path.prefix(depth(nodes[node].each))) }

    /// The node that gave a field of the row called `name`, and where, looking through sorting and
    /// filtering.
    func column(_ field: String, _ name: String, of rows: NodeID, _ path: EntryPath) -> (id: NodeID, path: EntryPath)? {
        let node = nodes[rows]
        switch node.operation {
        case let .collect(fields):
            guard let index = fields.firstIndex(of: field) else { return nil }
            return (node.inputs[index + 1], Array(path.prefix(depth(node.each))) + [name])
        case let .table(keys, fields):
            guard let row = keys.firstIndex(of: name), let index = fields.firstIndex(of: field) else { return nil }
            return (node.inputs[row * fields.count + index], path)
        case .rank, .only, .limit, .walk, .again: return column(field, name, of: node.inputs[0], path)
        default: return nil
        }
    }

    /// The node a value was handed on from unchanged: the case a choice took, or a field of a row.
    func handed(_ id: NodeID, _ path: EntryPath, in frame: Frame) -> (id: NodeID, path: EntryPath)? {
        let node = nodes[id]
        switch node.operation {
        case .choose: return chosenInput(node.inputs.map { frame[$0, path] }).map { (node.inputs[$0], path) }
        case let .pick(field):
            guard case let .known(.text(name)) = frame[node.inputs[0], path] else { return nil }
            return column(field, name, of: node.inputs[1], path)
        case let .at(field):
            let names = frame.keys(of: node.inputs[0], path)
            guard case let .known(.number(place)) = frame[node.inputs[1], path], place >= 0, place < Double(names.count) else { return nil }
            return column(field, names[Int(place)], of: node.inputs[0], path)
        default: return nil
        }
    }

    private func drawn(_ id: NodeID, _ path: EntryPath, in frame: Frame) -> Drawn {
        if let from = handed(id, path, in: frame) { return drawn(from.id, from.path, in: frame) }
        let node = nodes[id], own = own(path, id)
        guard case .known = frame[id, own] else { return Drawn(node: id, path: own, inside: []) }
        let parts: [(id: NodeID, path: EntryPath)] = switch node.operation {
        case .stack, .grid, .over, .fits, .hover: node.inputs.map { ($0, path) }
        case .padded, .sized: [(node.inputs[0], path)]
        case .button: if case .view = nodes[node.inputs[0]].kind { [(node.inputs[0], path)] } else { [] }
        case .card: node.inputs.dropFirst().map { ($0, path) }
        case let .rowViews(field, _, _, _): frame.keys(of: node.inputs[0], path).compactMap { column(field, $0, of: node.inputs[0], path) }
        default: []
        }
        return Drawn(node: id, path: own, inside: parts.map { drawn($0.id, $0.path, in: frame) })
    }
}

extension Frame {
    func keys(of rows: NodeID, _ path: EntryPath) -> [String] {
        if case let .known(.rows(rows)) = self[rows, path] { rows.map(\.key) } else { [] }
    }
}

private struct Seeking {
    static let most = 12

    let graph: Graph
    let frame: Frame
    var found: Because
    private var seen: Set<NodeID> = []

    init(graph: Graph, frame: Frame, found: Because) {
        self.graph = graph
        self.frame = frame
        self.found = found
    }

    mutating func look(_ id: NodeID, _ path: EntryPath, isStart: Bool = false) {
        guard seen.insert(id).inserted, found.steps.count < Self.most else { return }
        let node = graph.nodes[id]
        switch node.operation {
        case .constant, .fixed, .key: return
        case .source, .read, .previous:
            if !isStart { return add(id, path) }
        default:
            if !isStart, graph.names[id] != nil { return add(id, path) }
        }
        switch node.operation {
        case let .choose(cases, otherwise):
            let chosen = graph.nodes[id].inputs.map { frame[$0, path] }
            guard let taken = chosenInput(chosen) else {
                for index in cases.indices { look(node.inputs[index * 2], path) }
                return
            }
            let index = taken / 2, isOtherwise = taken == node.inputs.count - 1
            found.rules.append(Because.Rule(node: id, words: isOtherwise ? otherwise : cases[index]))
            // What follows when no case holds is because of all of them.
            for one in isOtherwise ? Array(cases.indices) : [index] { look(node.inputs[one * 2], path) }
            look(node.inputs[taken], path)
        case .pick, .at:
            look(node.inputs[node.operation.isPick ? 0 : 1], path)
            if let from = graph.handed(id, path, in: frame) { look(from.id, from.path) }
        case let .highest(field), let .reduce(_, field?), let .quantile(_, field):
            for name in frame.keys(of: node.inputs[0], path) { if let from = graph.column(field, name, of: node.inputs[0], path) {
                seen.remove(from.id)
                look(from.id, from.path)
            } }
        // What it was before says little; what it will be next is where it comes from.
        case let .previous(slot): if let next = graph.slots[slot]?.next { look(next, path) }
        case .collect: look(node.inputs[0], path)
        // A color has a name of its own that tells nothing; the rule behind it does.
        case .label, .icon, .drawing, .meter, .chart, .chartRows, .bars, .timeline:
            look(node.inputs[0], path)
            rule(node.inputs[1], path)
            for input in node.inputs.dropFirst(2) { look(input, path) }
        default: for input in node.inputs { look(input, path) }
        }
    }

    /// Looks for the rule that settled a value, through every place it was only handed on from.
    private mutating func rule(_ id: NodeID, _ path: EntryPath) {
        if case .choose = graph.nodes[id].operation { return look(id, path, isStart: true) }
        if let from = graph.handed(id, path, in: frame) { rule(from.id, from.path) } else { look(id, path) }
    }

    private mutating func add(_ id: NodeID, _ path: EntryPath) {
        let own = graph.own(path, id)
        guard let name = graph.title(id), !found.steps.contains(where: { $0.node == id && $0.path == own }) else { return }
        found.steps.append(.init(node: id, path: own, name: name, reading: frame[id, own]))
    }
}

private extension Operation {
    var isPick: Bool { if case .pick = self { true } else { false } }
}
