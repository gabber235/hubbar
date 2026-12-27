/// Assembles a graph and refuses one that can't work.
struct GraphBuilder {
    static let largest = 5000
    static let deepest = 4

    private struct Kept { let next: NodeID, each: NodeID? }
    /// A `for` that carries, by the node that goes through its list.
    private var carrying: [NodeID: [NodeID]] = [:]

    /// The collections whose entries are being written for, outermost first.
    private var loops: [NodeID] = []
    private var nodes: [Node] = []
    private var known: [Node: NodeID] = [:]
    private var names: [NodeID: String] = [:]
    private var outputs: [String: NodeID] = [:]
    private var read: [String: NodeID] = [:]
    private var kept: [String: Kept] = [:]
    private var histories: [String: NodeID] = [:]
    /// Where the fields of rows are given, by the node that gathers them.
    private var fields: [NodeID: [String: Place]] = [:]

    func kind(_ id: NodeID) -> Value.Kind { nodes[id].kind }

    func constant(_ id: NodeID) -> Value? {
        if case let .constant(value) = nodes[id].operation { return value }
        return nil
    }

    func source(_ id: NodeID) -> String? {
        if case let .source(name, _) = nodes[id].operation { return name }
        return nil
    }

    /// Adds a node, or gives the one that already does exactly this. It belongs to the innermost
    /// `for` that any of its inputs belongs to, or to `each`.
    mutating func add(_ operation: Operation, _ inputs: [NodeID] = [], kind: Value.Kind, each: NodeID? = nil) throws -> NodeID {
        let scope = try each ?? innermost(inputs)
        return try insert(Node(operation: operation, inputs: inputs, kind: kind, each: scope))
    }

    private mutating func insert(_ node: Node) throws -> NodeID {
        if let id = known[node] { return id }
        guard nodes.count < Self.largest else { throw ProgramError("the program is larger than \(Self.largest) nodes") }
        nodes.append(node)
        known[node] = nodes.count - 1
        return nodes.count - 1
    }

    private func innermost(_ inputs: [NodeID]) throws -> NodeID? {
        let places = try inputs.compactMap { id -> Int? in
            guard let each = nodes[id].each else { return nil }
            guard let place = loops.firstIndex(of: each) else { throw strayed(id) }
            return place
        }
        return places.max().map { loops[$0] }
    }

    mutating func constant(_ value: Value) throws -> NodeID { try add(.constant(value), kind: value.kind) }

    /// Names a node for people. A name from outside a function wins from the one inside it.
    mutating func name(_ id: NodeID, _ name: String) {
        guard constant(id) == nil else { return }
        func depth(_ name: String) -> Int { name.count { $0 == "." } }
        if let first = names[id], depth(first) <= depth(name) { return }
        names[id] = name
    }

    /// Says where the fields of rows are written.
    mutating func locate(_ rows: NodeID, _ given: Fields) {
        fields[rows] = Dictionary(given.map { ($0.field, $0.at) }) { first, _ in first }
    }

    /// Where a field of rows got its value, also after they were sorted, cut or gone over again.
    func place(of field: String, in rows: NodeID) -> Place? {
        if let known = fields[rows] { return known[field] }
        return switch nodes[rows].operation {
        case .rank, .only, .limit, .again, .walk: nodes[rows].inputs.first.flatMap { place(of: field, in: $0) }
        default: nil
        }
    }

    // MARK: Memory

    /// Entries that carry something on are gone through one after another, all in one moment. What
    /// lasts until the next moment has no place between them.
    private func checkMemory(_ what: String) throws {
        if let loop = loops.last, isWalk(loop) { throw ProgramError("\(what) can't be used in a for that carries. Do it outside, and take the entry with pick or at") }
    }

    private func isWalk(_ id: NodeID) -> Bool { if case .walk = nodes[id].operation { true } else { false } }

    mutating func previous(_ slot: String, starting: NodeID) throws -> NodeID {
        try checkMemory("previous")
        guard [.number, .text, .flag].contains(kind(starting)) else { throw ProgramError("slot \"\(slot)\" can keep a number, text, or true or false, not a \(kind(starting).name)") }
        let id = try add(.previous(slot), [starting], kind: kind(starting), each: loops.last)
        if let first = read[slot], first != id { throw ProgramError("slot \"\(slot)\" is read with two different starting values, or in two different places") }
        read[slot] = id
        return id
    }

    mutating func keep(_ slot: String, _ next: NodeID) throws {
        try checkMemory("keep")
        _ = try innermost([next])
        guard kept[slot] == nil else { throw ProgramError("slot \"\(slot)\" is kept twice") }
        kept[slot] = Kept(next: next, each: loops.last)
    }

    mutating func history(_ name: String, of input: NodeID, over: Double, every: Double) throws -> NodeID {
        try checkMemory("history")
        let id = try add(.history(name, over: over, every: every, sources: upstream(input)), [input], kind: .series, each: loops.last)
        if let first = histories[name], first != id { throw ProgramError("two different histories are called \"\(name)\"") }
        histories[name] = id
        return id
    }

    /// The sources a node is worked out from in the same moment.
    private func upstream(_ id: NodeID) -> [String] {
        var seen: Set<NodeID> = [], queue = [id], found: Set<String> = []
        while let id = queue.popLast() {
            guard seen.insert(id).inserted else { continue }
            if case let .source(name, _) = nodes[id].operation { found.insert(name) }
            queue += nodes[id].inputs + (nodes[id].each.map { [$0] } ?? [])
        }
        return found.sorted()
    }

    // MARK: Lists

    /// Something a `for` can go over: rows and lists are, and a reply is by the names in it.
    mutating func collection(_ id: NodeID) throws -> NodeID {
        switch kind(id) {
        case .rows, .entries: return id
        case .reply: return try add(.entries(path: "", by: nil), [id], kind: .entries)
        case let other: throw ProgramError("this goes over a list, a reply or rows, not a \(other.name)")
        }
    }

    /// Starts writing for each entry of a list or each row, and gives that list, the entry's name,
    /// and what was carried to the entry for each of `starts`.
    mutating func enter(_ entries: NodeID, carrying starts: [NodeID] = []) throws -> (list: NodeID, name: NodeID, carried: [NodeID]) {
        var list = entries
        if let loop = loops.last, isWalk(loop) { throw ProgramError("a for that carries has no other for inside it. Do that one first, and take from it with pick or at") }
        // A list from further out is gone over anew for each entry around this. Without that, what is
        // worked out inside would not know which of those entries it is for.
        if let loop = loops.last, nodes[entries].each != loop {
            _ = try innermost([entries])
            list = try add(.again, [entries], kind: kind(entries), each: loop)
        }
        if !starts.isEmpty {
            for start in starts where ![.number, .text, .flag].contains(kind(start)) { throw ProgramError("a for can carry a number, text, or true or false, not a \(kind(start).name)") }
            list = try add(.walk(nodes.count), [list] + starts, kind: kind(entries), each: loops.last)
        }
        guard loops.count < Self.deepest else { throw ProgramError("lists go at most \(Self.deepest) deep") }
        guard !loops.contains(list) else { throw ProgramError("this list is already being gone over") }
        _ = try innermost([list])
        loops.append(list)
        let carried = try starts.enumerated().map { try add(.carried($0.offset), kind: kind($0.element), each: list) }
        return (list, try add(.key, kind: .text, each: list), carried)
    }

    /// Ends what `enter` started and gives the rows.
    mutating func leave(_ fields: [(field: String, value: NodeID)], carrying nexts: [NodeID] = []) throws -> NodeID {
        guard let list = loops.last else { throw ProgramError("there is no list to end") }
        for (start, next) in zip(nodes[list].inputs.dropFirst(), nexts) where kind(start) != kind(next) { throw ProgramError("it starts carrying a \(kind(start).name) and goes on with a \(kind(next).name)") }
        for next in nexts { _ = try innermost([next]) }
        if !nexts.isEmpty { carrying[list] = nexts }
        let sorted = fields.sorted { $0.field < $1.field }
        for (field, value) in sorted {
            _ = try innermost([value])
            name(value, field)
        }
        // What an entry gave can come from a list further out, so the rows belong there too.
        let outer = sorted.map(\.value).filter { nodes[$0].each != list } + [list]
        loops.removeLast()
        let scope = try innermost(outer)
        let kinds = Dictionary(sorted.map { ($0.field, kind($0.value)) }) { first, _ in first }
        return try insert(Node(operation: .collect(fields: sorted.map(\.field)), inputs: [list] + sorted.map(\.value), kind: .rows(kinds), each: scope))
    }

    private func strayed(_ id: NodeID) -> ProgramError {
        ProgramError("\(names[id].map { "\"\($0)\"" } ?? "this value") belongs to one entry of a list and is used outside it. Give it as a field and use pick, highest or views")
    }

    // MARK: Results

    mutating func show(_ surface: String, _ view: NodeID) throws {
        guard let prefix = [Surface.bar, Surface.menu, Surface.notify].first(where: surface.hasPrefix), surface.count > prefix.count else {
            throw ProgramError("there is no place \"\(surface)\". Use \"bar.NAME\" for the menu bar, \"menu.NAME\" for what opens under it and \"notify.NAME\" for a notification")
        }
        let wanted: Value.Kind = prefix == Surface.notify ? .message : .view
        guard outputs[surface] == nil else { throw ProgramError("\"\(surface)\" is shown twice") }
        guard kind(view) == wanted else { throw ProgramError("\"\(surface)\" shows a \(kind(view).name), expected \(wanted == .view ? "a view like label or column" : "a message")") }
        _ = try innermost([view])
        outputs[surface] = view
    }

    mutating func choose(_ cases: [(name: String, condition: NodeID, result: NodeID)], otherwise: (name: String, result: NodeID)) throws -> NodeID {
        let kind = kind(otherwise.result)
        for one in cases {
            guard self.kind(one.condition) == .flag else { throw ProgramError("case \"\(one.name)\" asks a \(self.kind(one.condition).name), expected true or false") }
            guard self.kind(one.result) == kind else { throw ProgramError("case \"\(one.name)\" gives a \(self.kind(one.result).name), the others a \(kind.name)") }
        }
        return try add(
            .choose(cases: cases.map(\.name), otherwise: otherwise.name),
            cases.flatMap { [$0.condition, $0.result] } + [otherwise.result],
            kind: kind
        )
    }

    /// The finished graph, holding only what an output or a used slot depends on.
    func finish(_ code: [CodeMark]) throws -> Graph {
        guard !outputs.isEmpty else { throw ProgramError("nothing is shown. Add: show \"bar.NAME\" = label(...)") }
        for surface in outputs.keys.sorted() where surface.hasPrefix(Surface.menu) {
            let bar = Surface.bar + surface.dropFirst(Surface.menu.count)
            guard outputs[bar] != nil else { throw ProgramError("\"\(surface)\" can't be opened without \"\(bar)\" to click") }
        }
        for (slot, id) in read.sorted(by: { $0.key < $1.key }) {
            guard let next = kept[slot] else { throw ProgramError("slot \"\(slot)\" is read and never kept") }
            guard kind(next.next) == nodes[id].kind else { throw ProgramError("slot \"\(slot)\" starts as a \(nodes[id].kind.name) and keeps a \(kind(next.next).name)") }
            guard next.each == nodes[id].each else { throw ProgramError("slot \"\(slot)\" is read and kept in different places: both must be in a for over the same list, or both outside") }
        }
        if let unread = kept.keys.filter({ read[$0] == nil }).min() { throw ProgramError("slot \"\(unread)\" is kept and never read") }

        var used: Set<NodeID> = []
        var queue = Array(outputs.values)
        while let id = queue.popLast() {
            guard used.insert(id).inserted else { continue }
            queue += nodes[id].inputs + (nodes[id].each.map { [$0] } ?? [])
            if case let .previous(slot) = nodes[id].operation, let next = kept[slot] { queue.append(next.next) }
            queue += carrying[id] ?? []
        }
        let order = used.sorted()
        try checkButtons(order)
        for id in order {
            if case let .menuOpen(item) = nodes[id].operation, outputs[Surface.menu + item] == nil { throw ProgramError("there is no menu \"\(item)\" to be open: nothing shows \"\(Surface.menu)\(item)\"") }
        }
        let moved = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        var slots: [String: Graph.Slot] = [:]
        for id in order {
            if case let .previous(slot) = nodes[id].operation, let next = kept[slot], let place = moved[next.next] {
                slots[slot] = Graph.Slot(next: place, each: next.each.flatMap { moved[$0] })
            }
        }
        return Graph(
            nodes: order.map { id in
                Node(operation: nodes[id].operation, inputs: nodes[id].inputs.compactMap { moved[$0] }, kind: nodes[id].kind, each: nodes[id].each.flatMap { moved[$0] })
            },
            names: Dictionary(uniqueKeysWithValues: names.compactMap { id, name in moved[id].map { ($0, name) } }),
            code: code.map { mark in
                var mark = mark
                mark.node = mark.node.flatMap { moved[$0] }
                return mark
            },
            outputs: outputs.compactMapValues { moved[$0] },
            slots: slots,
            carrying: Dictionary(uniqueKeysWithValues: carrying.compactMap { id, nexts in moved[id].map { ($0, nexts.compactMap { moved[$0] }) } })
        )
    }

    /// A button nothing listens to, or a press no button makes, is a typing mistake.
    private func checkButtons(_ order: [NodeID]) throws {
        var offered: Set<String> = [], idle: Set<String> = [], awaited: Set<String> = [], asking: Set<String> = [], followed: Set<String> = []
        for id in order {
            switch nodes[id].operation {
            case let .button(press, about, asks):
                offered.insert(press)
                if asks, !about, nodes[id].each != nil { throw ProgramError("button \"\(press)\" is there for each entry and asks for something, so it needs about: to say which entry it is") }
                if asks { asking.insert(press) } else { idle.insert(press) }
            case let .waiting(press), let .answer(press): followed.insert(press)
            case let .pressed(press), let .about(press): awaited.insert(press)
            default: break
            }
        }
        if let press = awaited.subtracting(offered).min() { throw ProgramError("nothing shows a button with press: \"\(press)\"") }
        if let press = followed.subtracting(asking).min() { throw ProgramError("no button with press: \"\(press)\" asks for anything, so there is no answer to it") }
        if let press = idle.subtracting(awaited).min() { throw ProgramError("button \"\(press)\" does nothing: nothing reads pressed(\"\(press)\") and it asks for nothing") }
    }
}
