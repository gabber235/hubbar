struct Statement {
    indirect enum Body {
        case use(String)
        case function(Function)
        case define(String, at: Place, Expression)
        case keep(slot: Expression, next: Expression)
        /// What a `for` carries on to its next entry.
        case carry(String, at: Place, Expression)
        case show(String, at: Place, Expression)
        /// What a `for` gives for each entry.
        case give(Fields)
        case bare(Expression)
    }

    let place: Place
    let body: Body
}

typealias Fields = [(field: String, at: Place, value: Expression)]

struct Function {
    let name: String
    let place: Place
    /// Each with what it is when left out, if it can be.
    let parameters: [(name: String, at: Place, standard: Expression?)]
    let body: [Statement]

    var usage: String { "\(name)(\(parameters.map { $0.standard == nil ? $0.name : "\($0.name): optional" }.joined(separator: ", ")))" }
}

/// A name and where it is written.
typealias Named = (name: String, at: Place)
typealias Carrying = [(name: String, at: Place, start: Expression)]

struct Expression {
    indirect enum Body {
        case literal(Value)
        case name(String)
        case field(Expression, String, at: Place)
        case list([Expression])
        case call(String, [(label: String?, value: Expression)])
        case choose([(at: CodeMark.Case, condition: Expression, result: Expression)], otherwise: (at: CodeMark.Case, result: Expression))
        case table([(key: String, place: Place, fields: Fields)])
        case each(key: Named, item: Named, of: Expression, carrying: Carrying, [Statement])
    }

    let place: Place
    let body: Body
}

struct Parser {
    static let reserved: Set<String> = ["use", "func", "let", "keep", "show", "choose", "table", "if", "else", "for", "give", "in", "carry", "and", "or", "not", "true", "false"]
    private static let strength: [String: Int] = ["or": 1, "and": 2, "==": 3, "!=": 3, "<": 3, "<=": 3, ">": 3, ">=": 3, "+": 4, "-": 4, "*": 5, "/": 5]

    private let file: String
    private let tokens: [Token]
    private var index = 0
    private var depth = 0

    init(_ text: String, file: String) throws {
        self.file = file
        tokens = try HubbarProgram.tokens(text, file: file)
    }

    private var token: Token { tokens[index] }
    private var place: Place { token.place(in: file) }
    /// Whether this token is on the line of the one before. A line ends an expression, so nothing on
    /// the next line is pulled in by accident.
    private var continues: Bool { index > 0 && tokens[index - 1].line == token.line }

    private func fail(_ expected: String) -> ProgramError {
        let found = switch token.kind {
        case let .word(word): "\"\(word)\"" + (Self.reserved.contains(word) ? ", which has a meaning of its own" : "")
        case let .number(number): plain(number)
        case let .text(text): "text \"\(text)\""
        case let .symbol(symbol): "\"\(symbol)\""
        case .end: "the end"
        }
        return ProgramError("expected \(expected), found \(found)", at: place)
    }

    private mutating func next() { if index < tokens.count - 1 { index += 1 } }

    private mutating func take(_ wanted: String) -> Bool {
        guard token.kind == .symbol(wanted) || token.kind == .word(wanted) else { return false }
        next()
        return true
    }

    private mutating func expect(_ wanted: String) throws { guard take(wanted) else { throw fail("\"\(wanted)\"") } }

    private mutating func text() throws -> String {
        guard case let .text(text) = token.kind else { throw fail("a text in quotes") }
        next()
        return text
    }

    private mutating func name() throws -> String {
        guard case let .word(word) = token.kind, !Self.reserved.contains(word) else { throw fail("a name") }
        next()
        return word
    }

    private mutating func named() throws -> Named {
        let place = place
        return (try name(), place)
    }

    // MARK: Statements

    mutating func program() throws -> [Statement] {
        var statements: [Statement] = []
        while token.kind != .end { statements.append(try statement(top: true)) }
        return statements
    }

    private mutating func block() throws -> [Statement] {
        try expect("{")
        var statements: [Statement] = []
        while !take("}") { statements.append(try statement(top: false)) }
        return statements
    }

    private mutating func statement(top: Bool) throws -> Statement {
        let place = place
        if top, take("use") { return Statement(place: place, body: .use(try text())) }
        if top, take("func") { return Statement(place: place, body: .function(try function())) }
        if top, take("show") {
            let at = self.place
            let surface = try text()
            try expect("=")
            return Statement(place: place, body: .show(surface, at: at, try expression()))
        }
        if take("let") {
            let (name, at) = try named()
            try expect("=")
            return Statement(place: place, body: .define(name, at: at, try expression()))
        }
        if take("keep") {
            let slot = try expression()
            try expect("=")
            return Statement(place: place, body: .keep(slot: slot, next: try expression()))
        }
        if !top, take("carry") {
            let (name, at) = try named()
            try expect("=")
            return Statement(place: place, body: .carry(name, at: at, try expression()))
        }
        if !top, take("give") { return Statement(place: place, body: .give(try fields())) }
        return Statement(place: place, body: .bare(try expression()))
    }

    private mutating func function() throws -> Function {
        let place = place
        let name = try name()
        try expect("(")
        var parameters: [(name: String, at: Place, standard: Expression?)] = []
        while !take(")") {
            if !parameters.isEmpty { try expect(",") }
            let parameter = try named()
            parameters.append((parameter.name, parameter.at, take("=") ? try expression() : nil))
        }
        guard Set(parameters.map(\.name)).count == parameters.count else { throw ProgramError("\(name) has a parameter twice", at: place) }
        return Function(name: name, place: place, parameters: parameters, body: try block())
    }

    private mutating func fields() throws -> Fields {
        let place = place
        var fields: Fields = []
        repeat {
            let (field, at) = try named()
            try expect(":")
            fields.append((field, at, try expression()))
        } while take(",")
        guard Set(fields.map(\.field)).count == fields.count else { throw ProgramError("give has a field twice", at: place) }
        return fields
    }

    // MARK: Expressions

    private mutating func expression(above floor: Int = 0) throws -> Expression {
        depth += 1
        defer { depth -= 1 }
        guard depth < 100 else { throw ProgramError("nested more than 100 deep", at: place) }
        var left = try operand()
        while let (symbol, strength) = infix(), strength > floor {
            let place = place
            next()
            let right = try expression(above: strength)
            left = Expression(place: place, body: .call(symbol, [(nil, left), (nil, right)]))
        }
        return left
    }

    private func infix() -> (String, Int)? {
        guard continues else { return nil }
        switch token.kind {
        case let .symbol(symbol), let .word(symbol): return Self.strength[symbol].map { (symbol, $0) }
        default: return nil
        }
    }

    private mutating func operand() throws -> Expression {
        var operand = try simple()
        while continues, token.kind == .symbol(".") {
            let place = place
            next()
            let field = try named()
            operand = Expression(place: place, body: .field(operand, field.name, at: field.at))
        }
        return operand
    }

    private mutating func simple() throws -> Expression {
        let place = place
        func made(_ body: Expression.Body) -> Expression { Expression(place: place, body: body) }
        switch token.kind {
        case let .number(number):
            next()
            return made(.literal(.number(number)))
        case let .text(text):
            next()
            return made(.literal(.text(text)))
        default: break
        }
        if take("true") { return made(.literal(.flag(true))) }
        if take("false") { return made(.literal(.flag(false))) }
        if take("-") {
            if case let .number(number) = token.kind {
                next()
                return made(.literal(.number(-number)))
            }
            return made(.call("-", [(nil, made(.literal(.number(0)))), (nil, try operand())]))
        }
        // Binds tighter than `and`, looser than a comparison.
        if take("not") { return made(.call("not", [(nil, try expression(above: 2))])) }
        if take("(") {
            let inner = try expression()
            try expect(")")
            return inner
        }
        if take("[") {
            var items: [Expression] = []
            while !take("]") {
                if !items.isEmpty { try expect(",") }
                items.append(try expression())
            }
            return made(.list(items))
        }
        if take("choose") { return made(try choice()) }
        if take("table") { return made(try table()) }
        if take("for") {
            let key = try named()
            try expect(",")
            let item = try named()
            try expect("in")
            guard key.name != item.name else { throw ProgramError("the entry's name and the entry need names of their own", at: place) }
            let list = try expression()
            var carrying: Carrying = []
            if take("carry") {
                repeat {
                    let (name, at) = try named()
                    try expect("=")
                    carrying.append((name, at, try expression()))
                } while take(",")
            }
            return made(.each(key: key, item: item, of: list, carrying: carrying, try block()))
        }
        let name = try name()
        guard token.kind == .symbol("("), continues else { return made(.name(name)) }
        next()
        var arguments: [(label: String?, value: Expression)] = []
        while !take(")") {
            if !arguments.isEmpty { try expect(",") }
            var label: String?
            if case .word = token.kind, tokens[index + 1].kind == .symbol(":") {
                label = try self.name()
                next()
            }
            arguments.append((label, try expression()))
        }
        return made(.call(name, arguments))
    }

    private mutating func choice() throws -> Expression.Body {
        try expect("{")
        var cases: [(at: CodeMark.Case, condition: Expression, result: Expression)] = []
        func ended() -> Place { tokens[index - 1].place(in: file) }
        while true {
            let start = place
            if take("else") {
                let name = try text()
                try expect(":")
                let result = try expression()
                let written = CodeMark.Case(name: name, start: start, end: ended())
                try expect("}")
                return .choose(cases, otherwise: (written, result))
            }
            guard case .text = token.kind else { throw fail("a reason in quotes, or else") }
            let name = try text()
            try expect("if")
            let condition = try expression()
            try expect(":")
            let result = try expression()
            cases.append((CodeMark.Case(name: name, start: start, end: ended()), condition, result))
        }
    }

    private mutating func table() throws -> Expression.Body {
        try expect("{")
        var rows: [(key: String, place: Place, fields: Fields)] = []
        while !take("}") {
            let place = place
            let key = try text()
            try expect("give")
            rows.append((key, place, try fields()))
        }
        return .table(rows)
    }
}
