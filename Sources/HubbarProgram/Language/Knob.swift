/// A number, time, tone or text that is written in a program and can be changed on its own, without
/// knowing the language: how long to hold, when to warn, what a label says.
public struct Knob: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable { case number, time, text, choice([String]) }

    /// Where it is written: line and column, from 1.
    public let line: Int
    public let column: Int
    let length: Int
    /// What it is for, from the words around it: "hold of attention", "clock every".
    public let name: String
    public let kind: Kind
    /// As it is written, without the quotes of a text.
    public let value: String

    public var id: String { "\(line):\(column)" }
}

public extension ProgramText {
    /// Everything in the program's own text that can be changed by itself, from top to bottom.
    var knobs: [Knob] {
        guard let tokens = try? tokens(text, file: name) else { return [] }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        func written(_ token: Token) -> String { String(lines[token.line - 1].dropFirst(token.column - 1).prefix(token.length)) }
        var knobs: [Knob] = []
        /// The words brackets were opened after, with how many commas came since.
        var calls: [(word: String, commas: Int)] = []
        var named = ""
        for (index, token) in tokens.enumerated() {
            let before = index > 0 ? tokens[index - 1].kind : .end, earlier = index > 1 ? tokens[index - 2].kind : .end
            switch token.kind {
            case .symbol("("), .symbol("["), .symbol("{"):
                if case let .word(word) = before, !Parser.reserved.contains(word) { calls.append((word, 0)) } else { calls.append(("", 0)) }
            case .symbol(")"), .symbol("]"), .symbol("}"): _ = calls.popLast()
            case .symbol(","): if !calls.isEmpty { calls[calls.count - 1].commas += 1 }
            case .symbol("="): if case let .word(word) = before { named = word }
            case .number, .text:
                let call = calls.last { !$0.word.isEmpty }?.word ?? ""
                var name: String?, option: String?
                if before == .symbol("="), case let .word(word) = earlier { name = word }
                if before == .symbol(":"), case let .word(word) = earlier { (name, option) = (call.isEmpty ? word : "\(word) of \(call)", word) }
                if name == nil, let last = calls.last, !last.word.isEmpty { name = "\(last.word), value \(last.commas + 1)" }
                if name == nil, case let .symbol(symbol) = before, ["<", "<=", ">", ">=", "==", "!="].contains(symbol) { name = "\(named) \(symbol)" }
                guard let name else { continue }
                if case let .text(text) = token.kind {
                    if option == "tone" || option == "style" {
                        let all = option == "tone" ? View.Tone.named.map(\.key) : View.Style.allCases.map(\.rawValue)
                        if all.contains(text) { knobs.append(Knob(line: token.line, column: token.column, length: token.length, name: name, kind: .choice(all), value: text)) }
                    } else if ["label", "words", "button", "message"].contains(call), option == nil {
                        knobs.append(Knob(line: token.line, column: token.column, length: token.length, name: name, kind: .text, value: text))
                    }
                } else {
                    let value = written(token)
                    knobs.append(Knob(line: token.line, column: token.column, length: token.length, name: name, kind: value.last?.isLetter == true ? .time : .number, value: value))
                }
            default: break
            }
        }
        return knobs
    }

    /// The program's text with one knob at another value. Refuses what is not the same kind of thing,
    /// so nothing else can be written into a program this way.
    func setting(_ id: String, to value: String) throws -> String {
        guard let knob = knobs.first(where: { $0.id == id }) else { throw ProgramError("there is nothing to adjust at \(id)") }
        let written: String
        switch knob.kind {
        case .number, .time:
            guard let found = try? tokens(value, file: name), found.count == 2, case .number = found[0].kind else { throw ProgramError("\"\(value)\" is not a \(knob.kind == .time ? "time like 10s, 5m, 2h or 1d" : "number")") }
            guard knob.kind == .number || value.last?.isLetter == true else { throw ProgramError("\"\(value)\" needs a unit: s, m, h or d") }
            written = value
        case .text, .choice:
            if case let .choice(all) = knob.kind, !all.contains(value) { throw ProgramError("there is no \"\(value)\". There is: \(all.joined(separator: " "))") }
            guard !value.contains(where: \.isNewline) else { throw ProgramError("a text stays on one line") }
            written = "\"" + value.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") + "\""
        }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let line = lines[knob.line - 1]
        lines[knob.line - 1] = line.prefix(knob.column - 1) + written + line.dropFirst(knob.column - 1 + knob.length)
        return lines.joined(separator: "\n")
    }
}
