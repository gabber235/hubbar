/// What a program passes around while it is being built.
indirect enum Term {
    case node(NodeID)
    /// Values written between `[` and `]`.
    case list([Term])
    /// The row a `for` over rows is working on.
    case row(key: NodeID, of: NodeID)
}

/// Walks a program once and leaves a graph. Functions are written out where they are used.
struct Expander {
    /// Bounds the work, since functions calling functions can still double at every step.
    static let mostSteps = 50000
    /// Values inside values, through functions too.
    static let deepest = 200

    var graph = GraphBuilder()
    private var functions: [Function] = []
    private var globals: [String: Term] = [:]
    private var steps = 0
    private var depth = 0
    private var calls: [String] = []

    /// Runs a statement at the top of a program.
    mutating func run(_ statement: Statement) throws {
        try located(statement.place) { me in
            switch statement.body {
            case let .function(function):
                guard Word.named[function.name] == nil, !me.functions.contains(where: { $0.name == function.name }) else { throw ProgramError("\"\(function.name)\" already exists") }
                me.functions.append(function)
            case let .show(surface, view): try me.graph.show(surface, me.node(view, me.globals, below: me.functions.count))
            case .bare: throw ProgramError("this value goes nowhere. Start with let, show or keep")
            default:
                var scope = me.globals
                _ = try me.step(statement, &scope, below: me.functions.count)
                me.globals = scope
            }
        }
    }

    private mutating func located<Result>(_ place: String, _ work: (inout Expander) throws -> Result) throws -> Result {
        do { return try work(&self) } catch let error as ProgramError { throw error.at(place) }
    }

    /// `visible` is how many functions this code can see: only those written before it, which is
    /// what makes recursion impossible.
    private mutating func step(_ statement: Statement, _ scope: inout [String: Term], below visible: Int) throws -> Term? {
        switch statement.body {
        case let .define(name, expression):
            guard scope[name] == nil else { throw ProgramError("\"\(name)\" already has a value", at: statement.place) }
            let term = try term(expression, scope, below: visible)
            label(term, (calls + [name]).joined(separator: "."))
            scope[name] = term
            return nil
        case let .keep(slot, next):
            let node = try node(slot, scope, below: visible)
            guard case let .text(name)? = graph.constant(node) else { throw ProgramError("a slot needs a fixed name", at: statement.place) }
            let value = try self.node(next, scope, below: visible)
            try located(statement.place) { try $0.graph.keep(name, value) }
            return nil
        case let .bare(expression): return try term(expression, scope, below: visible)
        case .give: throw ProgramError("give goes at the end of a for", at: statement.place)
        case .carry: throw ProgramError("carry goes in a for that starts with it, like: for name, item in list carry left = 100 { ... carry left = left - 1 }", at: statement.place)
        case .use, .function, .show: throw ProgramError("this only goes at the top of a program", at: statement.place)
        }
    }

    private mutating func label(_ term: Term, _ name: String) {
        switch term {
        case let .node(id): graph.name(id, name)
        case let .list(items): for (index, item) in items.enumerated() { label(item, "\(name)[\(index + 1)]") }
        case .row: break
        }
    }

    private mutating func node(_ expression: Expression, _ scope: [String: Term], below visible: Int) throws -> NodeID {
        switch try term(expression, scope, below: visible) {
        case let .node(id): return id
        case .list: throw ProgramError("got a list where one value goes", at: expression.place)
        case .row: throw ProgramError("got a whole row where one value goes. Take a field of it, like row.score", at: expression.place)
        }
    }

    private mutating func term(_ expression: Expression, _ scope: [String: Term], below visible: Int) throws -> Term {
        steps += 1
        guard steps <= Self.mostSteps else { throw ProgramError("the program takes more than \(Self.mostSteps) steps to build", at: expression.place) }
        depth += 1
        defer { depth -= 1 }
        guard depth <= Self.deepest else { throw ProgramError("values and functions are nested more than \(Self.deepest) deep", at: expression.place) }
        return try located(expression.place) { me in
            switch expression.body {
            case let .literal(value): return .node(try me.graph.constant(value))
            case let .name(name):
                guard let term = scope[name] else {
                    let near = scope.keys.filter { $0.contains(name) || name.contains($0) }.sorted()
                    throw ProgramError("nothing is called \"\(name)\" here" + (near.isEmpty ? "" : ". There is: \(near.joined(separator: " "))"))
                }
                return term
            case let .field(whole, field):
                guard case let .row(key, rows) = try me.term(whole, scope, below: visible) else { throw ProgramError("only a row of a for has fields. Read a reply with number, text or flag") }
                return .node(try me.graph.add(.pick(field), [key, rows], kind: me.kind(of: field, in: rows)))
            case let .list(items): return .list(try items.map { try me.term($0, scope, below: visible) })
            case let .table(rows): return .node(try me.table(rows, scope, below: visible))
            case let .each(key, item, collection, carrying, body): return .node(try me.each(key, item, of: collection, carrying, body, scope, below: visible))
            case let .choose(cases, otherwise):
                let made = try cases.map { (name: $0.name, condition: try me.node($0.condition, scope, below: visible), result: try me.node($0.result, scope, below: visible)) }
                return .node(try me.graph.choose(made, otherwise: (otherwise.name, me.node(otherwise.result, scope, below: visible))))
            case let .call(name, arguments):
                if let index = me.functions[..<visible].firstIndex(where: { $0.name == name }) { return try me.call(index, arguments, scope, below: visible, from: expression.place) }
                if me.functions.contains(where: { $0.name == name }) { throw ProgramError("\"\(name)\" can only be used after it is written, so nothing can call itself") }
                var plain: [Term] = []
                var options: [String: Term] = [:]
                for argument in arguments {
                    let term = try me.term(argument.value, scope, below: visible)
                    guard let label = argument.label else {
                        plain.append(term)
                        continue
                    }
                    guard options.updateValue(term, forKey: label) == nil else { throw ProgramError("\(name) has \(label): twice") }
                }
                // A row is no value of its own, so this one can't be a node like the other words.
                if name == "pick", plain.count == 2, options.isEmpty, case let .node(key) = plain[0], case let .node(rows) = plain[1], case .rows = me.graph.kind(rows), me.graph.kind(key) == .text {
                    return .row(key: key, of: rows)
                }
                return .node(try Call.apply(name, plain, options: options, to: &me.graph, functions: me.functions.map(\.name)))
            }
        }
    }

    private func kind(of field: String, in rows: NodeID) throws -> Value.Kind {
        guard case let .rows(fields) = graph.kind(rows) else { throw ProgramError("this has no fields") }
        guard let kind = fields[field] else { throw ProgramError("there is no field \"\(field)\". Fields: \(fields.keys.sorted().joined(separator: " "))") }
        return kind
    }

    // MARK: Lists

    /// Writes a block once for every entry the collection will have. How many is only known while
    /// running; what happens for each is fixed here.
    private mutating func each(_ key: String, _ item: String, of collection: Expression, _ carrying: [(name: String, start: Expression)], _ body: [Statement], _ scope: [String: Term], below visible: Int) throws -> NodeID {
        guard Set([key, item] + carrying.map(\.name)).count == carrying.count + 2 else { throw ProgramError("a for has a name twice") }
        for name in [key, item] + carrying.map(\.name) where scope[name] != nil { throw ProgramError("\"\(name)\" already has a value") }
        guard case let .give(fields)? = body.last?.body else { throw ProgramError("a for ends with give, like: give score: score") }
        let entries = try graph.collection(node(collection, scope, below: visible))
        let (list, name, carried) = try graph.enter(entries, carrying: carrying.map { try node($0.start, scope, below: visible) })
        var inner = scope
        inner[key] = .node(name)
        for (one, id) in zip(carrying, carried) {
            graph.name(id, (calls + [one.name]).joined(separator: "."))
            inner[one.name] = .node(id)
        }
        if case .rows = graph.kind(list) {
            inner[item] = .row(key: name, of: list)
        } else {
            inner[item] = .node(try graph.add(.item, [list], kind: .reply, each: list))
        }
        var nexts: [String: NodeID] = [:]
        for statement in body.dropLast() {
            if case let .carry(name, next) = statement.body {
                guard carrying.contains(where: { $0.name == name }) else { throw ProgramError("this for carries no \"\(name)\"", at: statement.place) }
                guard nexts.updateValue(try node(next, inner, below: visible), forKey: name) == nil else { throw ProgramError("\"\(name)\" is carried twice", at: statement.place) }
                continue
            }
            guard try step(statement, &inner, below: visible) == nil else { throw ProgramError("this value goes nowhere. A for gives values with give", at: statement.place) }
        }
        let given = try fields.map { ($0.field, try node($0.value, inner, below: visible)) }
        return try graph.leave(given, carrying: carrying.map { one in
            guard let next = nexts[one.name] else { throw ProgramError("this for never says what it carries on. Add: carry \(one.name) = ...") }
            return next
        })
    }

    /// Rows written out one by one, for things that are not alike.
    private mutating func table(_ rows: [(key: String, place: String, fields: Fields)], _ scope: [String: Term], below visible: Int) throws -> NodeID {
        guard let first = rows.first else { throw ProgramError("a table needs a row, like: \"Codex\" give score: 3") }
        guard Set(rows.map(\.key)).count == rows.count else { throw ProgramError("a table has a name twice") }
        let names = first.fields.map(\.field).sorted()
        var kinds: [String: Value.Kind] = [:]
        var inputs: [NodeID] = []
        for row in rows {
            guard row.fields.map(\.field).sorted() == names else { throw ProgramError("every row gives the same fields: \(names.joined(separator: " "))", at: row.place) }
            for name in names {
                guard let value = row.fields.first(where: { $0.field == name })?.value else { continue }
                let id = try node(value, scope, below: visible)
                if let kind = kinds[name], kind != graph.kind(id) { throw ProgramError("\"\(name)\" is a \(graph.kind(id).name) here and a \(kind.name) in the row before", at: value.place) }
                kinds[name] = graph.kind(id)
                inputs.append(id)
            }
        }
        return try graph.add(.table(keys: rows.map(\.key), fields: names), inputs, kind: .rows(kinds))
    }

    // MARK: Functions

    private mutating func call(_ index: Int, _ arguments: [(label: String?, value: Expression)], _ scope: [String: Term], below visible: Int, from place: String) throws -> Term {
        let function = functions[index]
        var inner: [String: Term] = [:]
        for (position, argument) in arguments.enumerated() {
            guard let name = argument.label ?? (position < function.parameters.count ? function.parameters[position].name : nil),
                  function.parameters.contains(where: { $0.name == name }), inner[name] == nil else { throw ProgramError("wrong values for \(function.name). Use: \(function.usage)") }
            inner[name] = try term(argument.value, scope, below: visible)
        }
        for parameter in function.parameters where inner[parameter.name] == nil {
            guard let standard = parameter.standard else { throw ProgramError("\(function.name) needs \(parameter.name). Use: \(function.usage)") }
            inner[parameter.name] = try term(standard, [:], below: index)
        }
        calls.append(function.name)
        defer { calls.removeLast() }
        do {
            return try body(of: function, inner, below: index)
        } catch let error as ProgramError {
            // The cause is usually what was handed over, so say who did.
            throw ProgramError("\(error.problem) (in \(function.name), used at \(place))", at: error.place, word: error.word)
        }
    }

    private mutating func body(of function: Function, _ scope: [String: Term], below visible: Int) throws -> Term {
        var scope = scope
        for (index, statement) in function.body.enumerated() {
            guard let term = try step(statement, &scope, below: visible) else { continue }
            guard index == function.body.count - 1 else { throw ProgramError("this value goes nowhere. Only the last line of a function gives one", at: statement.place) }
            return term
        }
        throw ProgramError("\(function.name) gives nothing. End it with a value")
    }
}
