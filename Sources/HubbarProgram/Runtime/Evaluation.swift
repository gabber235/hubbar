import Foundation

/// One moment of a program being worked out, from its first node to its last. A node is only worked
/// out again when something it depends on is not what it was the moment before. A program with a
/// forecast takes some 15 ms to work out whole, and one that shows the time is worked out each second.
struct Evaluation {
    /// What the moment before left to compare with.
    struct Before: Sendable {
        let cells: [Frame.Cell]
        let entered: [NodeID: [EntryPath]]
        /// The slots that moment changed, so what `previous` gives now is new.
        let moved: Set<String>
    }

    let graph: Graph
    /// The state with what this moment brought already in it.
    let state: RuntimeState
    let moment: Moment
    let press: View.Button?
    private let before: Before?
    private let calendar: Calendar
    private(set) var cells: [Frame.Cell]
    /// The entries of every list something is worked out for.
    private var entered: [NodeID: [EntryPath]] = [:]
    private var changed: [Bool]
    private var changedEntries: Set<NodeID> = []
    /// Inside a `for` that carries: what its nodes hold for the entry it is at, and what is carried.
    private var walking: [NodeID: Reading] = [:]
    private var carried: [Reading] = []

    init(graph: Graph, state: RuntimeState, moment: Moment, press: View.Button?, before: Before?) {
        self.graph = graph
        self.state = state
        self.moment = moment
        self.press = press
        self.before = before
        cells = before?.cells ?? Array(repeating: .one(.missing("not worked out")), count: graph.nodes.count)
        changed = Array(repeating: before == nil, count: graph.nodes.count)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = state.zone.flatMap { TimeZone(identifier: $0) } ?? .gmt
        self.calendar = calendar
    }

    func before(moved: Set<String>) -> Before { Before(cells: cells, entered: entered, moved: moved) }
    func hasChanged(_ id: NodeID) -> Bool { changed[id] }

    /// Whether any list around something may have gained or lost an entry, or can be read again.
    func hasChanged(listsAround each: NodeID?) -> Bool {
        var next = each
        while let list = next {
            if changed[list] { return true }
            next = graph.nodes[list].each
        }
        return false
    }

    mutating func run() throws {
        for (id, node) in graph.nodes.enumerated() {
            // The nodes inside a `for` that carries wait for the one that gathers them.
            if let each = node.each, graph.walks[each] != nil { continue }
            if case .collect = node.operation, let walk = graph.walks[node.inputs[0]] { self.walk(node.inputs[0], walk) }
            if isDue(node) { settle(id, work(out: node)) }
            if graph.lists.contains(id) { try enter(id, node) }
        }
    }

    private func isDue(_ node: Node) -> Bool {
        guard let before else { return true }
        if node.inputs.contains(where: { changed[$0] }) || node.each.map(changedEntries.contains) == true { return true }
        return switch node.operation {
        case .now, .arrived, .pressed, .about, .menuOpen, .answer, .waiting: true
        case let .source(name, _), let .replied(name): moment.replies[name] != nil || moment.failures[name] != nil
        case let .previous(slot): before.moved.contains(slot)
        case let .history(_, _, _, sources): sources.isEmpty || sources.contains(where: arrived)
        default: false
        }
    }

    private mutating func settle(_ id: NodeID, _ cell: Frame.Cell) {
        changed[id] = before == nil || cells[id] != cell
        if changed[id] { cells[id] = cell }
    }

    private func work(out node: Node) -> Frame.Cell {
        guard let each = node.each else { return .one(reading(of: node, [])) }
        return .each(Dictionary(uniqueKeysWithValues: paths(each).map { ($0, reading(of: node, $0)) }))
    }

    private mutating func enter(_ id: NodeID, _ node: Node) throws {
        if let known = before?.entered[id], !changed[id], node.each.map(changedEntries.contains) != true {
            entered[id] = known
            return
        }
        let found = paths(node.each).flatMap { path in (Self.keys(cells[id].reading(at: path)) ?? []).map { path + [$0] } }
        guard found.count <= Runtime.mostPaths else { throw ProgramError("\(graph.names[id].map { "\"\($0)\"" } ?? "a list") has \(found.count) entries in all, more than \(Runtime.mostPaths)") }
        if before?.entered[id] != found { changedEntries.insert(id) }
        entered[id] = found
    }

    /// Goes through a list entry by entry, since each needs what the one before carried on.
    private mutating func walk(_ list: NodeID, _ walk: Graph.Walk) {
        let node = graph.nodes[list]
        // What it starts with and what it carries on can come from outside it too.
        guard changed[list] || changedEntries.contains(list) || (node.inputs.dropFirst() + walk.nexts).contains(where: { changed[$0] }) || walk.members.contains(where: { isDue(graph.nodes[$0]) }) else { return }
        var found: [NodeID: [EntryPath: Reading]] = [:]
        for outer in paths(node.each) {
            carried = node.inputs.dropFirst().map { cells[$0].reading(at: outer) }
            for key in Self.keys(cells[list].reading(at: outer)) ?? [] {
                let path = outer + [key]
                walking = [:]
                for id in walk.members {
                    let reading = reading(of: graph.nodes[id], path)
                    walking[id] = reading
                    found[id, default: [:]][path] = reading
                }
                carried = walk.nexts.map { input($0, path) }
            }
        }
        (walking, carried) = ([:], [])
        for id in walk.members { settle(id, .each(found[id] ?? [:])) }
    }

    private func input(_ id: NodeID, _ path: EntryPath) -> Reading { walking[id] ?? cells[id].reading(at: path) }

    func paths(_ each: NodeID?) -> [EntryPath] { each.map { entered[$0] ?? [] } ?? [[]] }

    /// Whether an entry is known to be gone: a list it was in, or one around that, came without it.
    func left(_ path: EntryPath, _ each: NodeID?) -> Bool {
        var lists: [NodeID] = [], next = each
        while let list = next { (lists, next) = ([list] + lists, graph.nodes[list].each) }
        for (depth, list) in lists.enumerated() where depth < path.count {
            guard let keys = Self.keys(cells[list].reading(at: Array(path.prefix(depth)))) else { return false }
            if !keys.contains(path[depth]) { return true }
        }
        return false
    }

    /// Whether a list had an entry the moment before and now comes without it, wherever it is.
    func lost(_ entry: String, from list: NodeID) -> Bool {
        guard let before, changedEntries.contains(list), before.entered[list]?.contains(where: { $0.last == entry }) == true else { return false }
        return isReadable(list) && !paths(list).contains { $0.last == entry }
    }

    private func isReadable(_ list: NodeID) -> Bool {
        let outer = graph.nodes[list].each
        return outer.map(isReadable) != false && paths(outer).allSatisfy { Self.keys(cells[list].reading(at: $0)) != nil }
    }

    /// The names in a list, or nil when it could not be read.
    private static func keys(_ reading: Reading) -> [String]? {
        switch reading {
        case let .known(.entries(entries)): entries.map(\.key)
        case let .known(.rows(rows)): rows.map(\.key)
        default: nil
        }
    }

    // MARK: One node

    private func reading(of node: Node, _ path: EntryPath) -> Reading {
        if case let .collect(fields) = node.operation { return collect(fields, node.inputs, path) }
        let inputs = node.inputs.map { input($0, path) }
        switch node.operation {
        case let .constant(value): return .known(value)
        case let .fixed(view): return .known(.view(view))
        case let .source(name, _):
            guard let last = state.latest[name] else { return .missing("no reply from \(name) yet") }
            if let problem = last.problem { return .failed("\(name): \(problem)") }
            return last.reply.map { .known(.reply($0)) } ?? .missing("no reply from \(name) yet")
        case let .arrived(name): return .known(.flag(arrived(name)))
        case let .replied(name): return state.latest[name]?.repliedAt.map { .known(.number($0)) } ?? .missing("\(name) has not replied yet")
        case let .now(every): return .known(.number((moment.at / every).rounded(.down) * every))
        case let .pressed(name):
            guard let press, press.press == name else { return .known(.flag(false)) }
            guard let about = inputs.first else { return .known(.flag(true)) }
            return about.value.map { .known(.flag($0 == press.about.map(Value.text))) } ?? about
        case let .about(name): return press.flatMap { $0.press == name ? $0.about : nil }.map { .known(.text($0)) } ?? .missing("\"\(name)\" was not pressed now")
        case let .menuOpen(item): return .known(.flag(state.open?.contains(item) == true))
        case let .previous(slot): return state.slots[slot]?[path].map { .known($0.value) } ?? inputs[0]
        case let .history(name, over, every, sources): return history(state.histories[name]?[path] ?? [], inputs[0], over: over, every: every, fresh: sources.isEmpty || sources.contains(where: arrived))
        case let .waiting(press): return .known(.flag(asked(press, inputs.first)?.isWaiting == true))
        case let .answer(press):
            guard let asked = asked(press, inputs.first) else { return .missing("nothing was asked with \"\(press)\"") }
            return asked.problem.map(Reading.failed) ?? asked.reply.map { .known(.reply($0)) } ?? .missing("waiting for an answer")
        case .walk, .again: return inputs[0]
        case let .carried(index): return carried[index]
        case let .steps(count): return .known(.rows((0 ..< count).map { Row(key: String($0), fields: ["index": .known(.number(Double($0)))]) }))
        case .key: return path.last.map { .known(.text($0)) } ?? .failed("no entry")
        case .item: return item(inputs[0], path)
        case let .table(keys, fields):
            return .known(.rows(keys.enumerated().map { index, key in
                Row(key: key, fields: Dictionary(uniqueKeysWithValues: zip(fields, inputs.dropFirst(index * fields.count))))
            }))
        case .isKnown: return .known(.flag(inputs[0].value != nil))
        case .isMissing: if case .missing = inputs[0] { return .known(.flag(true)) } else { return .known(.flag(false)) }
        case .isFailed: if case .failed = inputs[0] { return .known(.flag(true)) } else { return .known(.flag(false)) }
        case .reason:
            switch inputs[0] {
            case let .missing(reason), let .failed(reason): return .known(.text(reason))
            case .known: return .missing("nothing is wrong with it")
            }
        case .and: return logic(inputs, settles: false)
        case .or: return logic(inputs, settles: true)
        case let .reduce(reduction, field): return reduce(reduction, field, inputs)
        case let .choose(cases, _):
            guard let chosen = chosenInput(inputs) else { return stuck(cases, inputs) }
            return inputs[chosen]
        case let .stack(axis, gap, align): return .known(.view(.stack(axis, inputs.map(part), gap: gap, align: align)))
        case let .padded(points): return .known(.view(.padded(part(inputs[0]), points)))
        case let .grid(across): return .known(.view(.grid(inputs.map(part), across: across)))
        case .over: return .known(.view(.over(inputs.map(part))))
        case let .fits(within): return .known(.view(.fits(inputs.map(part), within: within)))
        case let .sized(width, height): return .known(.view(.sized(part(inputs[0]), width: width, height: height)))
        case .hover: return .known(.view(.hover(part(inputs[0]), detail: part(inputs[1]))))
        case let .meter(shape, hasMark, hasThen):
            guard case let .known(.number(percent)) = inputs[0] else { return inputs[0] }
            func share(_ value: Double) -> Double { min(100, max(0, value)) }
            return levels(inputs, [hasMark, hasThen]) { tone, levels in .known(.view(.meter(shape, percent: share(percent), tone: tone, mark: levels[0].map(share), then: levels[1].map(share)))) }
        case let .bars(field, names, hasLevel, hasDone):
            guard case let .known(.rows(rows)) = inputs[0] else { return inputs[0] }
            return levels(inputs, [hasLevel, hasDone]) { tone, levels in parts(rows, field, names) { .known(.view(.bars($0, tone: tone, level: levels[0], done: levels[1]))) } }
        case let .timeline(field, hasMost):
            guard case let .known(.rows(rows)) = inputs[0] else { return inputs[0] }
            if let problem = inputs[2 ... 3].first(where: { $0.value == nil }) { return problem }
            return levels(inputs, [true, true, hasMost]) { tone, levels in blocks(rows, field, from: levels[0] ?? 0, to: levels[1] ?? 0, of: levels[2]) { .known(.view(.timeline($0, tone: tone))) } }
        case .card:
            guard case let .known(.flag(active)) = inputs[0] else { return inputs[0] }
            return .known(.view(.card(inputs.dropFirst().map(part), active: active)))
        default: break
        }
        // Everything else needs all its inputs, and passes on why one is not there.
        if let problem = inputs.first(where: { $0.value == nil }) { return problem }
        return strict(node.operation, inputs.compactMap(\.value))
    }

    private func asked(_ press: String, _ about: Reading?) -> RuntimeState.Asked? {
        var subject: String?
        if let about {
            guard case let .known(.text(text)) = about else { return nil }
            subject = text
        }
        return state.asked[RuntimeState.key(press, subject)]
    }

    private func arrived(_ source: String) -> Bool {
        switch moment.replies[source] {
        case nil, .failed?: false
        default: true
        }
    }

    private func item(_ list: Reading, _ path: EntryPath) -> Reading {
        guard case let .known(.entries(entries)) = list, let entry = entries.first(where: { $0.key == path.last }) else { return .failed("no entry") }
        return Self.reading(of: entry)
    }

    private static func reading(of entry: Entry) -> Reading {
        switch entry.item {
        case .null: .missing("\(entry.key) is not reported")
        case let .failed(problem): .failed("\(entry.key): \(problem)")
        case let item: .known(.reply(item))
        }
    }

    private func collect(_ fields: [String], _ inputs: [NodeID], _ path: EntryPath) -> Reading {
        let list = input(inputs[0], path)
        guard let keys = Self.keys(list) else { return list }
        return .known(.rows(keys.map { key in
            Row(key: key, fields: Dictionary(uniqueKeysWithValues: zip(fields, inputs.dropFirst()).map { ($0, cells[$1].reading(at: path + [key])) }))
        }))
    }

    private func part(_ reading: Reading) -> View {
        if case let .known(.view(view)) = reading { return view }
        return .trouble(reading.description)
    }

    /// What it is compared with may be missing, and is then left out. The rest it needs.
    private func levels(_ inputs: [Reading], _ given: [Bool], _ view: (View.Tone, [Double?]) -> Reading) -> Reading {
        guard let tone = inputs[1].value else { return inputs[1] }
        var extra = inputs.dropFirst(2)
        var levels: [Double?] = []
        for isGiven in given {
            switch isGiven ? extra.popFirst() : nil {
            case let .known(.number(level))?: levels.append(level)
            case let .failed(problem)?: return .failed(problem)
            default: levels.append(nil)
            }
        }
        return toned(tone) { view($0, levels) }
    }

    /// Adds a reading that came in now. One per `every` stays, the last of it, and what is older than
    /// `over` goes when a new one comes, so nothing changes in between.
    private func history(_ samples: [Sample], _ input: Reading, over: Double, every: Double, fresh: Bool) -> Reading {
        guard fresh, case let .known(.number(value)) = input else {
            if samples.isEmpty { return input.value == nil ? input : .known(.series([])) }
            return .known(.series(samples))
        }
        func step(_ time: Double) -> Double { (time / every).rounded(.down) }
        var samples = samples.filter { moment.at - $0.at < over }
        if let last = samples.last, step(last.at) == step(moment.at) { samples.removeLast() }
        return .known(.series(samples + [Sample(at: moment.at, value: value)]))
    }

    private func logic(_ inputs: [Reading], settles: Bool) -> Reading {
        if inputs.contains(.known(.flag(settles))) { return .known(.flag(settles)) }
        return inputs.first { $0.value == nil } ?? .known(.flag(!settles))
    }

    /// Why a choice could not go on: it met a case it can't settle, and skipping that is a guess.
    private func stuck(_ cases: [String], _ inputs: [Reading]) -> Reading {
        for (index, name) in cases.enumerated() {
            switch inputs[index * 2] {
            case let .missing(reason): return .missing("can't tell whether \"\(name)\": \(reason)")
            case let .failed(reason): return .failed("can't tell whether \"\(name)\": \(reason)")
            case .known: continue
            }
        }
        return .failed("no case fits")
    }

    // MARK: Numbers together

    /// Skips what is missing and fails when one failed, so a total never hides a problem.
    private func reduce(_ reduction: Operation.Reduction, _ field: String?, _ inputs: [Reading]) -> Reading {
        var samples: [Sample] = []
        var readings = inputs
        if let field {
            guard case let .known(.rows(rows)) = inputs[0] else { return inputs[0] }
            readings = rows.compactMap { $0.fields[field] }
        } else if case let .known(.series(series))? = inputs.first {
            samples = series
            readings = series.map { .known(.number($0.value)) }
        }
        var numbers: [Double] = []
        for reading in readings {
            if case .failed = reading { return reading }
            if case let .known(.number(number)) = reading { numbers.append(number) }
        }
        guard let first = numbers.first, let last = numbers.last else {
            return readings.first ?? .missing("there is nothing to take the \(reduction.rawValue) of yet")
        }
        let sum = numbers.reduce(0, +)
        let result: Double? = switch reduction {
        case .least: numbers.min()
        case .most: numbers.max()
        case .sum: sum
        case .average: sum / Double(numbers.count)
        case .first: first
        case .last: last
        case .trend: Self.slope(samples)
        case .middle: Self.quantile(numbers, 0.5)
        }
        guard let result else { return .missing("a trend needs two readings") }
        return result.isFinite ? .known(.number(result)) : .failed("the \(reduction.rawValue) has no answer")
    }

    /// The value that so much of the numbers is at or below, between two of them when it falls there.
    private static func quantile(_ numbers: [Double], _ share: Double) -> Double? {
        let sorted = numbers.sorted()
        guard let last = sorted.last else { return nil }
        let place = share * Double(sorted.count - 1), below = Int(place)
        return below + 1 < sorted.count ? sorted[below] + (sorted[below + 1] - sorted[below]) * (place - Double(below)) : last
    }

    /// The change per second of the straight line that fits best.
    private static func slope(_ samples: [Sample]) -> Double? {
        guard let start = samples.first?.at, samples.count > 1 else { return nil }
        let count = Double(samples.count)
        let times = samples.map { $0.at - start }
        let middle = times.reduce(0, +) / count, level = samples.map(\.value).reduce(0, +) / count
        let spread = times.reduce(0) { $0 + ($1 - middle) * ($1 - middle) }
        guard spread > 0 else { return nil }
        return zip(times, samples).reduce(0) { $0 + ($1.0 - middle) * ($1.1.value - level) } / spread
    }

    // MARK: Work that needs all its inputs

    private func strict(_ operation: Operation, _ values: [Value]) -> Reading {
        switch (operation, values.first, values.count > 1 ? values[1] : nil) {
        case let (.entries(path, by), .reply(reply)?, _): return Self.entries(path, by, in: reply)
        case let (.read(path, kind), .reply(reply)?, _): return Self.read(path, as: kind, from: reply)
        case let (.has, .text(name)?, .entries(entries)?): return .known(.flag(entries.contains { $0.key == name }))
        case let (.has, .text(name)?, .rows(rows)?): return .known(.flag(rows.contains { $0.key == name }))
        case let (.entry, .text(name)?, .entries(entries)?): return entries.first { $0.key == name }.map(Self.reading) ?? .missing("nothing is called \"\(name)\"")
        case let (.count, .entries(entries)?, _): return .known(.number(Double(entries.count)))
        case let (.count, .rows(rows)?, _): return .known(.number(Double(rows.count)))
        case let (.count, .series(samples)?, _): return .known(.number(Double(samples.count)))
        case let (.at(field), .rows(rows)?, .number(place)?):
            guard place >= 0, place < Double(rows.count) else { return .missing("there is no entry \(plain(place)), only \(rows.count)") }
            return rows[Int(place)].fields[field] ?? .failed("no \(field)")
        case let (.quantile(share, field), .rows(rows)?, _):
            var numbers: [Double] = []
            for row in rows {
                switch row.fields[field] {
                case let .known(.number(number))?: numbers.append(number)
                case let .failed(problem)?: return .failed(problem)
                default: break
                }
            }
            return Self.quantile(numbers, share).map { .known(.number($0)) } ?? .missing("there is nothing to take it of yet")
        case let (.highest(field), .rows(rows)?, _): return Self.highest(rows, field)
        case let (.pick(field), .text(name)?, .rows(rows)?): return rows.first { $0.key == name }?.fields[field] ?? .missing("nothing is called \"\(name)\"")
        case let (.rank(field, highestFirst), .rows(rows)?, _): return .known(.rows(Self.rank(rows, field, highestFirst: highestFirst)))
        case let (.only(field), .rows(rows)?, _): return Self.only(rows, field)
        case let (.limit(count), .rows(rows)?, _): return .known(.rows(Array(rows.prefix(count))))
        case let (.rowViews(field, axis, gap, align), .rows(rows)?, _): return .known(.view(.stack(axis, rows.compactMap { $0.fields[field].map(part) }, gap: gap, align: align)))
        case let (.shape(form), tone?, _): return toned(tone) { .known(.view(.shape(form, tone: $0))) }
        case let (.arithmetic(.plus), .text(a)?, .text(b)?): return .known(.text(a + b))
        case let (.arithmetic(operation), .number(a)?, .number(b)?):
            let result = switch operation {
            case .plus: a + b
            case .minus: a - b
            case .times: a * b
            case .over: a / b
            }
            return result.isFinite ? .known(.number(result)) : .failed("\(plain(a)) \(operation.rawValue) \(plain(b)) has no answer")
        case let (.round(digits), .number(number)?, _):
            let scale = pow(10, Double(digits)), rounded = (number * scale).rounded() / scale
            return .known(.number(rounded.isFinite ? rounded : number))
        case let (.floor, .number(number)?, _): return .known(.number(number.rounded(.down)))
        case let (.clock(part), .number(time)?, _): return .known(.number(self.part(part, of: time)))
        case (.draw, _, _): return .known(.number(Self.draw(values)))
        case let (.compare(comparison), a?, b?): return Self.compare(comparison, a, b)
        case let (.not, .flag(flag)?, _): return .known(.flag(!flag))
        case let (.format(template), _, _): return .known(.text(template.written(with: values, in: calendar)))
        case let (.label(style), .text(text)?, tone?): return toned(tone) { .known(.view(.label(text, style: style, tone: $0))) }
        case let (.icon, .text(name)?, tone?): return toned(tone) { .known(.view(.icon(name, tone: $0))) }
        case let (.drawing(drawing), .text(says)?, tone?): return toned(tone) { .known(.view(.drawing(drawing, says: says, tone: $0))) }
        case let (.chart, .series(samples)?, tone?): return toned(tone) { .known(.view(.chart(samples.map(\.value), tone: $0))) }
        case let (.chartRows(field), .rows(rows)?, tone?): return parts(rows, field, nil) { parts in toned(tone) { .known(.view(.chart(parts.map(\.value), tone: $0))) } }
        case let (.parts(field, names), .rows(rows)?, _): return parts(rows, field, names) { .known(.view(.parts($0))) }
        case let (.message, .text(title)?, .text(body)?):
            guard values.count > 2, case let .flag(isDue) = values[2] else { return .failed("a message needs when:") }
            return .known(.message(Message(title: title, body: body, isDue: isDue)))
        case let (.button(press, about, asks), .text(title)?, _): return .known(.view(.button(Self.button(title, press, about: about, asks: asks, values.dropFirst()))))
        case let (.button(press, about, asks), .view(face)?, _): return .known(.view(.pressable(face, Self.button(face.spoken, press, about: about, asks: asks, values.dropFirst()))))
        case let (.request(action, names), _, _):
            let texts = values.compactMap { if case let .text(text) = $0 { text } else { nil } }
            return .known(.request(Request(action: action, arguments: Dictionary(uniqueKeysWithValues: zip(names, texts)))))
        default: return .failed("\(operation) can't take \(values.map(\.kind.name))")
        }
    }

    /// The rows as amounts by name. One that is missing is left out, and one that failed is told.
    private func parts(_ rows: [Row], _ field: String, _ names: String?, _ view: ([View.Part]) -> Reading) -> Reading {
        var parts: [View.Part] = []
        for row in rows {
            var name = row.key
            if let names, case let .known(.text(text))? = row.fields[names] { name = text }
            switch row.fields[field] {
            case let .known(.number(number))?: parts.append(.init(name: name, value: number))
            case let .failed(problem)?: return .failed(problem)
            default: break
            }
        }
        return view(parts)
    }

    /// The rows as blocks between two times. What is outside them, has no time or is nothing is left out.
    private func blocks(_ rows: [Row], _ field: String?, from: Double, to: Double, of most: Double?, _ view: ([View.Block]) -> Reading) -> Reading {
        guard to > from else { return .failed("a timeline needs to: to be after from:") }
        var found: [(start: Double, end: Double, height: Double)] = []
        for row in rows {
            var numbers: [Double] = []
            for name in ["start", "end"] + (field.map { [$0] } ?? []) {
                switch row.fields[name] {
                case let .known(.number(number))?: numbers.append(number)
                case let .failed(problem)?: return .failed(problem)
                default: break
                }
            }
            guard numbers.count == (field == nil ? 2 : 3), numbers[1] > from, numbers[0] < to, numbers[1] >= numbers[0], field == nil || numbers[2] > 0 else { continue }
            found.append((max(numbers[0], from), min(numbers[1], to), field == nil ? 1 : numbers[2]))
        }
        let highest = field == nil ? 1 : max(most ?? found.map(\.height).max() ?? 1, .leastNonzeroMagnitude)
        return view(found.map { .init(start: ($0.start - from) / (to - from), end: ($0.end - from) / (to - from), height: min(1, $0.height / highest)) })
    }

    private func part(_ part: Operation.ClockPart, of time: Double) -> Double {
        let date = Date(timeIntervalSince1970: time)
        return switch part {
        case .hour: Double(calendar.component(.hour, from: date))
        // Monday is 1 and Sunday 7.
        case .weekday: Double((calendar.component(.weekday, from: date) + 5) % 7 + 1)
        case .midnight: calendar.startOfDay(for: date).timeIntervalSince1970
        }
    }

    /// A number from 0 up to 1 that looks random and only depends on the values.
    private static func draw(_ values: [Value]) -> Double {
        var state: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in values.map(\.exact).joined(separator: "|").utf8 { state = (state ^ UInt64(byte)) &* 0x100_0000_01B3 }
        state = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        state = (state ^ (state >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((state ^ (state >> 31)) >> 11) / Double(1 << 53)
    }

    private func toned(_ tone: Value, _ view: (View.Tone) -> Reading) -> Reading {
        guard case let .text(name) = tone, let tone = View.Tone(name) else { return .failed("there is no tone \(tone)") }
        return view(tone)
    }

    private static func button(_ title: String, _ press: String, about: Bool, asks: Bool, _ rest: ArraySlice<Value>) -> View.Button {
        var rest = rest
        var subject: String?, request: Request?
        if about, case let .text(text)? = rest.popFirst() { subject = text }
        if asks, case let .request(asked)? = rest.popFirst() { request = asked }
        return View.Button(title: title, press: press, about: subject, asks: request)
    }

    private static func compare(_ comparison: Operation.Comparison, _ a: Value, _ b: Value) -> Reading {
        switch comparison {
        case .equal: return .known(.flag(a == b))
        case .unequal: return .known(.flag(a != b))
        default: break
        }
        guard case let .number(a) = a, case let .number(b) = b else { return .failed("only numbers are more or less") }
        return .known(.flag(comparison == .less ? a < b : comparison == .atMost ? a <= b : comparison == .more ? a > b : a >= b))
    }

    // MARK: Rows

    private static func number(_ row: Row, _ field: String) -> Double? {
        if case let .known(.number(number))? = row.fields[field] { number } else { nil }
    }

    /// The first wins a tie.
    private static func highest(_ rows: [Row], _ field: String) -> Reading {
        guard let first = rows.first else { return .missing("the list is empty") }
        var best: (key: String, score: Double)?
        for row in rows {
            if let score = number(row, field), score > best?.score ?? -.infinity { best = (row.key, score) }
        }
        return best.map { .known(.text($0.key)) } ?? first.fields[field] ?? .failed("no \(field)")
    }

    private static func rank(_ rows: [Row], _ field: String, highestFirst: Bool) -> [Row] {
        rows.enumerated().sorted { one, other in
            switch (number(one.element, field), number(other.element, field)) {
            case let (a?, b?) where a != b: highestFirst ? a > b : a < b
            case (_?, nil): true
            case (nil, _?): false
            default: one.offset < other.offset
            }
        }.map(\.element)
    }

    /// A row whose condition can't be settled is a problem of the whole, as leaving it out or in
    /// would be a guess.
    private static func only(_ rows: [Row], _ field: String) -> Reading {
        var kept: [Row] = []
        for row in rows {
            guard let condition = row.fields[field] else { continue }
            guard case let .known(.flag(stays)) = condition else { return condition }
            if stays { kept.append(row) }
        }
        return .known(.rows(kept))
    }

    // MARK: Replies

    private enum Found { case part(JSON), problem(Reading) }

    private static func walk(_ path: String, in reply: JSON) -> Found {
        var found = reply
        var walked: [String] = []
        for key in path.split(separator: ".").map(String.init) {
            guard case let .object(fields) = found else { return .problem(.failed("\(walked.isEmpty ? "the reply" : walked.joined(separator: ".")) is \(found.kindName), expected an object")) }
            walked.append(key)
            guard let next = fields[key], next != .null else { return .problem(.missing("\(walked.joined(separator: ".")) is not reported")) }
            if case let .failed(problem) = next { return .problem(.failed("\(walked.joined(separator: ".")): \(problem)")) }
            found = next
        }
        return .part(found)
    }

    private static func read(_ path: String, as kind: Value.Kind, from reply: JSON) -> Reading {
        switch walk(path, in: reply) {
        case let .problem(problem): return problem
        case let .part(found):
            switch (kind, found) {
            case let (.number, .number(number)): return .known(.number(number))
            case let (.number, .text(text)):
                // Only plain decimals: Double() alone also takes "nan", "inf" and hexadecimal.
                guard text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }), let number = Double(text) else {
                    return .failed("\(path) is \"\(text.prefix(40))\", expected a number")
                }
                return .known(.number(number))
            case let (.text, .text(text)): return .known(.text(text))
            case let (.flag, .flag(flag)): return .known(.flag(flag))
            default: return .failed("\(path) is \(found.kindName), expected \(kind.name)")
            }
        }
    }

    private static func entries(_ path: String, _ by: String?, in reply: JSON) -> Reading {
        let name = path.isEmpty ? "the reply" : path
        switch walk(path, in: reply) {
        case let .problem(problem): return problem
        case let .part(.object(fields)):
            guard by == nil else { return .failed("\(name) has names of its own, so by: is not needed") }
            guard fields.count <= Runtime.mostEntries else { return .failed("\(name) has \(fields.count) entries, more than \(Runtime.mostEntries)") }
            return .known(.entries(fields.sorted { $0.key < $1.key }.map { Entry(key: $0.key, item: $0.value) }))
        case let .part(.list(items)):
            guard items.count <= Runtime.mostEntries else { return .failed("\(name) has \(items.count) entries, more than \(Runtime.mostEntries)") }
            var entries: [Entry] = [], seen: Set<String> = []
            for (index, item) in items.enumerated() {
                var key = String(index + 1)
                if let by {
                    switch walk(by, in: item) {
                    case let .part(.text(text)): key = text
                    case let .part(.number(number)): key = plain(number)
                    default: return .failed("entry \(index + 1) of \(name) has no name in \"\(by)\"")
                    }
                }
                guard seen.insert(key).inserted else { return .failed("two entries of \(name) are called \"\(key)\"") }
                entries.append(Entry(key: key, item: item))
            }
            return .known(.entries(entries))
        case let .part(other): return .failed("\(name) is \(other.kindName), expected a list or an object")
        }
    }
}

/// Which input a choice took: the result of its first true case, or the last input, the one
/// otherwise. Nil when it met a case it could not settle, since skipping that one would be a guess.
func chosenInput(_ inputs: [Reading]) -> Int? {
    for index in stride(from: 0, to: inputs.count - 1, by: 2) {
        switch inputs[index] {
        case .known(.flag(true)): return index + 1
        case .known: continue
        case .missing, .failed: return nil
        }
    }
    return inputs.count - 1
}
