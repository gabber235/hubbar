public extension Graph {
    /// The surfaces and named values someone can ask about.
    var askable: [String] { Set(surfaces + names.values).sorted() }

    /// The value of a surface or a named value, with the entries it was worked out for.
    func readings(of name: String, in frame: Frame) throws -> [(path: EntryPath, reading: Reading)] {
        let id = try find(name)
        return (frame.paths(of: id) ?? [[]]).map { ($0, frame[id, $0]) }
    }

    /// Why a value is what it is in `frame`: the case each choice took, those it passed over, and
    /// what is behind them, down to the sources. `path` is the entry, for a value of a list.
    func explain(_ name: String, _ path: EntryPath = [], in frame: Frame) throws -> String {
        let root = try entry(name, path, in: frame)
        return why(root, path, in: frame).lines.enumerated().map { $0 == 0 ? "\(name)\(Self.bracketed(path)) at \(plain(frame.at)) = \(frame[root, path])" : $1 }.joined(separator: "\n")
    }

    /// The same as a tree, for a surface or a value by its name.
    func why(_ name: String, _ path: EntryPath = [], in frame: Frame) throws -> Reason { try why(entry(name, path, in: frame), path, in: frame) }

    private func entry(_ name: String, _ path: EntryPath, in frame: Frame) throws -> NodeID {
        let root = try find(name)
        let paths = frame.paths(of: root)
        if let paths, !paths.contains(path) {
            throw ProgramError(paths.isEmpty ? "\"\(name)\" is worked out for each entry, and there are none now" : "\"\(name)\" is worked out for each entry. Add one of: \(paths.map(Self.words).joined(separator: ", "))")
        }
        if paths == nil, !path.isEmpty { throw ProgramError("\"\(name)\" is one value, not one for each entry") }
        return root
    }

    static func words(_ path: EntryPath) -> String { path.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ") }
    static func bracketed(_ path: EntryPath) -> String { path.isEmpty ? "" : "[\(path.joined(separator: " > "))]" }
}

extension Graph {
    /// Finds a surface, or a value by the name its author gave it.
    func find(_ name: String) throws -> NodeID {
        if let id = outputs[name] { return id }
        let found = names.filter { $0.value == name }.keys.sorted()
        if let id = found.first, found.count == 1 { return id }
        if found.count > 1 { throw ProgramError("\(found.count) values are called \"\(name)\": \(found.map { "n\($0)" }.joined(separator: " ")). Ask for one of those") }
        if name.hasPrefix("n"), let id = Int(name.dropFirst()), nodes.indices.contains(id) { return id }
        let near = askable.filter { $0.contains(name) || name.contains($0) }
        throw ProgramError("nothing is called \"\(name)\". \(near.isEmpty ? "There is" : "Did you mean"): \((near.isEmpty ? askable : near).joined(separator: " "))")
    }

    /// A node in a few words, using the author's names for what it is made of.
    func phrase(_ id: NodeID, inside: Bool = false) -> String {
        if !inside, let name = names[id] { return name }
        let node = nodes[id]
        let inputs = node.inputs.map { phrase($0) }
        let all = inputs.joined(separator: ", ")
        func quoted(_ text: String) -> String { "\"\(text)\"" }
        return switch node.operation {
        case let .constant(value): value.description
        case let .fixed(view): view.description
        case let .source(name, every): "source(\(quoted(name)), every: \(plain(every))s)"
        case let .arrived(name): "arrived(\(name))"
        case let .replied(name): "replied(\(name))"
        case let .now(every): "now(every: \(plain(every))s)"
        case let .pressed(name): "pressed(\(([quoted(name)] + inputs).joined(separator: ", ")))"
        case let .about(name): "about(\(quoted(name)))"
        case let .menuOpen(item): "menu_open(\(quoted(item)))"
        case let .waiting(press): "waiting(\(([quoted(press)] + inputs).joined(separator: ", ")))"
        case let .answer(press): "answer(\(([quoted(press)] + inputs).joined(separator: ", ")))"
        case .again: inputs[0]
        case .walk: "\(inputs[0]), one after another carrying \(inputs.dropFirst().joined(separator: ", "))"
        case .carried: "what the entry before carried on"
        case let .steps(count): "steps(\(count))"
        case let .previous(slot): "previous(\(quoted(slot)))"
        case let .history(name, over, every, _): "history(\(quoted(name)), \(all), over: \(plain(over))s, every: \(plain(every))s)"
        case let .entries(path, _): path.isEmpty ? inputs[0] : "list(\(inputs[0]), \(quoted(path)))"
        case .key: "its name"
        case .item: "its entry"
        case let .collect(fields): "for each of \(inputs[0]) give \(fields.joined(separator: ", "))"
        case let .table(keys, fields): "table of \(keys.joined(separator: ", ")) with \(fields.joined(separator: ", "))"
        case .has: "has(\(all))"
        case let .read(path, kind): "\(kind == .flag ? "flag" : kind.name)(\(inputs[0]), \(quoted(path)))"
        case let .arithmetic(operation): "(\(inputs[0]) \(operation.rawValue) \(inputs[1]))"
        case let .round(digits): "round(\(inputs[0]), \(digits))"
        case .floor: "floor(\(inputs[0]))"
        case let .clock(part): "\(part.rawValue)(\(inputs[0]))"
        case .draw: "draw(\(all))"
        case let .compare(comparison): "\(inputs[0]) \(comparison.rawValue) \(inputs[1])"
        case .and: "(\(inputs[0]) and \(inputs[1]))"
        case .or: "(\(inputs[0]) or \(inputs[1]))"
        case .not: "not \(inputs[0])"
        case .isKnown: "known(\(inputs[0]))"
        case .isMissing: "missing(\(inputs[0]))"
        case .isFailed: "failed(\(inputs[0]))"
        case .reason: "reason(\(inputs[0]))"
        case let .reduce(reduction, field): "\(reduction.rawValue)(\((inputs + (field.map { [quoted($0)] } ?? [])).joined(separator: ", ")))"
        case let .quantile(share, field): "quantile(\(inputs[0]), \(quoted(field)), \(plain(share)))"
        case let .at(field): "at(\(all), \(quoted(field)))"
        case .count: "count(\(inputs[0]))"
        case let .highest(field): "highest(\(inputs[0]), \(quoted(field)))"
        case let .pick(field): "pick(\(all), \(quoted(field)))"
        case .entry: "pick(\(all))"
        case let .rank(field, highestFirst): "sorted(\(inputs[0]), \(quoted(field)), first: \(quoted(highestFirst ? "highest" : "lowest")))"
        case let .only(field): "only(\(inputs[0]), \(quoted(field)))"
        case let .limit(count): "top(\(inputs[0]), \(count))"
        case let .choose(cases, otherwise): "choose(\((cases + [otherwise]).joined(separator: " | ")))"
        case let .format(template): "write(\(([quoted(template.text)] + inputs).joined(separator: ", ")))"
        case .label: "label(\(inputs[0]))"
        case .icon: "icon(\(inputs[0]))"
        case let .meter(shape, _, _): "\(shape == .bar ? "gauge" : "ring")(\(inputs[0]))"
        case .chart: "chart(\(inputs[0]))"
        case let .chartRows(field): "chart(\(inputs[0]), \(quoted(field)))"
        case let .bars(field, _, _, _): "bars(\(inputs[0]), \(quoted(field)))"
        case let .parts(field, _): "parts(\(inputs[0]), \(quoted(field)))"
        case let .button(press, _, _): "button(\(all), press: \(quoted(press)))"
        case let .request(action, _): "request(\(([quoted(action)] + inputs).joined(separator: ", ")))"
        case let .shape(form): "shape(\(quoted(form.rawValue)))"
        case let .padded(points): "padded(\(inputs[0]), \(plain(points)))"
        case let .stack(axis, _, _): "\(axis.rawValue)(\(inputs.count) views)"
        case let .grid(across): "grid(\(inputs.count) views, across: \(across))"
        case .over: "over(\(inputs.count) views)"
        case let .fits(within): "fits(\(inputs.count) views\(within.map { ", within: \(plain($0))" } ?? ""))"
        case .sized: "sized(\(inputs[0]))"
        case .hover: "hover(\(inputs[0]), \(inputs[1]))"
        case .message: "message(\(inputs[0]), \(inputs[1]), when: \(inputs[2]))"
        case .card: "card(\(inputs.count - 1) views, active: \(inputs[0]))"
        case let .rowViews(field, axis, _, _): "views(\(inputs[0]), \(quoted(field)), as: \(quoted(axis.rawValue)))"
        }
    }
}

public extension Graph {
    /// What the program asks for, remembers, shows and could request, before it has seen any data.
    var summary: String {
        var lines = ["fingerprint \(fingerprint), \(nodes.count) nodes", "asks for:"]
        lines += sources.sorted { $0.key < $1.key }.map { "  \($0.key) every \(plain($0.value))s" }
        if sources.isEmpty { lines.append("  nothing") }
        if let step = ticks.min() { lines.append("looks at the time every \(plain(step))s") }
        if !actions.isEmpty { lines += ["could request, when a button is pressed:"] + actions.map { "  \($0)" } }
        let memories = slots.sorted { $0.key < $1.key }.map { "  \($0.key)\(scope($0.value.each)), then \(phrase($0.value.next))" }
            + nodes.indices.compactMap { id in if case .history = nodes[id].operation { "  \(phrase(id, inside: true))\(scope(nodes[id].each))" } else { nil } }
        if !memories.isEmpty { lines += ["remembers:"] + memories }
        lines += ["shows:"] + surfaces.filter { !$0.hasPrefix(Surface.notify) }.map { "  \($0)" }
        let messages = surfaces.filter { $0.hasPrefix(Surface.notify) }
        if !messages.isEmpty { lines += ["tells, with a notification:"] + messages.map { "  \($0)" } }
        return lines.joined(separator: "\n")
    }

    /// Every value it works out, in order.
    var plan: String {
        nodes.indices.compactMap { id in
            if case .constant = nodes[id].operation { return nil }
            return "n\(id)\(scope(nodes[id].each)): \(names[id].map { "\($0) = " } ?? "")\(phrase(id, inside: true))"
        }.joined(separator: "\n")
    }

    private func scope(_ each: NodeID?) -> String { each.map { " for each of \(phrase($0))" } ?? "" }
}

/// One step of an explanation: a value and what it is made of, or a case of a choice.
public struct Reason: Hashable, Sendable, Encodable {
    public enum Mark: String, Sendable, Encodable {
        case value
        /// The case a choice took, one it passed over, and one it could not settle.
        case took = "TOOK", passed = "no", stuck = "STUCK"
        /// Not worked out here, only pointed to.
        case note = "see"
    }

    public let mark: Mark
    /// What the author called it, and for which entry.
    public let name: String?
    public let path: EntryPath
    /// How it is worked out, or the case's own reason.
    public let work: String
    /// What it is now.
    public let value: String?
    /// Whether it was told in full before.
    public let isRepeat: Bool
    public var inside: [Reason] = []

    /// One line for each step, those inside further in.
    var lines: [String] {
        let head = switch mark {
        case .value: "\(name.map { "\($0)\(Graph.bracketed(path)) = " } ?? "")\(work) -> \(value ?? "")\(isRepeat ? " (above)" : "")"
        case .note: work
        default: "\(mark.rawValue) \(work)"
        }
        return [head] + inside.flatMap(\.lines).map { "  \($0)" }
    }
}

extension Graph {
    func why(_ id: NodeID, _ path: EntryPath, in frame: Frame) -> Reason {
        var telling = Telling(graph: self, frame: frame)
        return telling.reason(id, path) ?? Reason(mark: .value, name: names[id], path: path, work: phrase(id, inside: true), value: frame[id, path].description, isRepeat: false)
    }
}

private struct Telling {
    private struct Told: Hashable { let id: NodeID, path: EntryPath }

    let graph: Graph
    let frame: Frame
    private var told: Set<Told> = []

    init(graph: Graph, frame: Frame) {
        self.graph = graph
        self.frame = frame
    }

    /// Nil for what says nothing, such as a number written in the program.
    mutating func reason(_ id: NodeID, _ path: EntryPath) -> Reason? {
        let node = graph.nodes[id]
        switch node.operation {
        case .constant, .fixed(.spacer), .fixed(.divider): return nil
        default: break
        }
        let path = Array(path.prefix(graph.depth(node.each)))
        let isRepeat = !told.insert(Told(id: id, path: path)).inserted
        var reason = Reason(mark: .value, name: graph.names[id], path: path, work: graph.phrase(id, inside: true), value: frame[id, path].description, isRepeat: isRepeat)
        if !isRepeat { reason.inside = inside(id, path) }
        return reason
    }

    private mutating func inside(_ id: NodeID, _ path: EntryPath) -> [Reason] {
        let node = graph.nodes[id]
        switch node.operation {
        case let .choose(cases, otherwise): return choice(node, cases, otherwise, path)
        case let .pick(field):
            var found = [reason(node.inputs[0], path)]
            if case let .known(.text(name)) = frame[node.inputs[0], path], let column = column(field, name, of: node.inputs[1], path) { found.append(reason(column.id, column.path)) }
            return found.compactMap(\.self)
        case let .at(field):
            var found = [reason(node.inputs[1], path)]
            let names = names(in: node.inputs[0], path)
            if case let .known(.number(place)) = frame[node.inputs[1], path], place >= 0, place < Double(names.count), let column = column(field, names[Int(place)], of: node.inputs[0], path) { found.append(reason(column.id, column.path)) }
            return found.compactMap(\.self)
        case let .highest(field):
            // The winner first.
            let winner = frame[id, path].value
            let names = names(in: node.inputs[0], path)
            return columns(field, names.filter { winner == .text($0) } + names.filter { winner != .text($0) }, of: node.inputs[0], path)
        case let .reduce(_, field?), let .quantile(_, field): return columns(field, names(in: node.inputs[0], path), of: node.inputs[0], path)
        case let .rowViews(field, _, _, _), let .chartRows(field), let .bars(field, _, _, _), let .parts(field, _):
            let names = names(in: node.inputs[0], path)
            guard let first = names.first, let column = column(field, first, of: node.inputs[0], path) else { return [reason(node.inputs[0], path)].compactMap(\.self) }
            return [note("one for each of: \(Self.few(names)). Ask for \(graph.names[column.id] ?? "n\(column.id)") with a name")]
        case .collect:
            let names = names(in: id, path), list = [reason(node.inputs[0], path)].compactMap(\.self)
            guard !names.isEmpty else { return list }
            return list + [note("each of its values is worked out for: \(Self.few(names)). Ask for one with a name")]
        case let .source(name, _): return frame.replied[name].map { [note("replied \(duration(frame.at - $0)) before")] } ?? []
        default: return node.inputs.compactMap { reason($0, path) }
        }
    }

    private static func few(_ names: [String]) -> String { names.prefix(12).joined(separator: ", ") + (names.count > 12 ? " and \(names.count - 12) more" : "") }

    private func note(_ words: String) -> Reason { Reason(mark: .note, name: nil, path: [], work: words, value: nil, isRepeat: false) }

    private func names(in rows: NodeID, _ path: EntryPath) -> [String] {
        if case let .known(.rows(rows)) = frame[rows, path] { rows.map(\.key) } else { [] }
    }

    /// A field of so many rows. More than a person reads is only counted.
    private mutating func columns(_ field: String, _ names: [String], of rows: NodeID, _ path: EntryPath) -> [Reason] {
        let most = 12
        let found = names.prefix(most).compactMap { column(field, $0, of: rows, path) }.compactMap { reason($0.id, $0.path) }
        return found + (names.count > most ? [note("and \(names.count - most) more")] : [])
    }

    /// The node that gave a field of the row called `name`, and where, looking through sorting and
    /// filtering.
    private func column(_ field: String, _ name: String, of rows: NodeID, _ path: EntryPath) -> (id: NodeID, path: EntryPath)? {
        let node = graph.nodes[rows]
        switch node.operation {
        case let .collect(fields):
            guard let index = fields.firstIndex(of: field) else { return nil }
            return (node.inputs[index + 1], Array(path.prefix(graph.depth(node.each))) + [name])
        case let .table(keys, fields):
            guard let row = keys.firstIndex(of: name), let index = fields.firstIndex(of: field) else { return nil }
            return (node.inputs[row * fields.count + index], path)
        case .rank, .only, .limit, .walk, .again: return column(field, name, of: node.inputs[0], path)
        default: return nil
        }
    }

    private mutating func choice(_ node: Node, _ cases: [String], _ otherwise: String, _ path: EntryPath) -> [Reason] {
        func step(_ mark: Reason.Mark, _ work: String, _ inside: [Reason?]) -> Reason {
            Reason(mark: mark, name: nil, path: path, work: work, value: nil, isRepeat: false, inside: inside.compactMap(\.self))
        }
        let inputs = node.inputs.map { frame[$0, path] }
        let chosen = chosenInput(inputs)
        var steps: [Reason] = []
        for (index, name) in cases.enumerated() {
            let condition = node.inputs[index * 2]
            let words = "\"\(name)\" if \(graph.phrase(condition))"
            // The condition itself is told by the mark, so only what is behind it is left to tell.
            let behind = told.insert(Told(id: condition, path: Array(path.prefix(graph.depth(graph.nodes[condition].each))))).inserted ? inside(condition, path) : []
            if chosen == index * 2 + 1 { return steps + [step(.took, words, behind + [reason(node.inputs[index * 2 + 1], path)])] }
            if inputs[index * 2].value == nil { return steps + [step(.stuck, words, behind)] }
            steps.append(step(.passed, words, behind))
        }
        return steps + [step(.took, "\"\(otherwise)\" otherwise", [reason(node.inputs[node.inputs.count - 1], path)])]
    }
}
