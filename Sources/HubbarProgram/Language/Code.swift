/// Where a word is written in a program or a library.
public struct Place: Hashable, Sendable, CustomStringConvertible {
    /// Such as `machines.hub`.
    public let file: String
    /// Both from 1.
    public let line: Int
    public let column: Int
    public let length: Int

    public var description: String { "\(file):\(line):\(column)" }
}

/// A word in the code and what it stands for. A function's words have one for every place it is used
/// from, since they stand for something else each time.
public struct CodeMark: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A name being given a value, and one being used.
        case defined, used
        /// One of the language's own words, and one of the program's functions.
        case word, function
        /// Which case it took follows from the moment: see `Graph.taken`.
        case choice([Case])
    }

    /// A case of a choice, from its reason up to the end of its result.
    public struct Case: Hashable, Sendable {
        public let name: String
        public let start: Place
        public let end: Place
    }

    public let place: Place
    public let name: String
    public let kind: Kind
    /// The uses of functions this is inside of, outermost first.
    public let calls: [Place]
    /// What it is worked out by; nil when nothing that is shown depends on it, or it is no single value.
    public internal(set) var node: NodeID?
    /// Where the name got its value; for a function, where it is written.
    public let definition: Place?
    /// For what is handed to a function: what the caller wrote there.
    public let given: Place?

    public init(place: Place, name: String, kind: Kind, calls: [Place], node: NodeID?, definition: Place? = nil, given: Place? = nil) {
        (self.place, self.name, self.kind, self.calls, self.node, self.definition, self.given) = (place, name, kind, calls, node, definition, given)
    }
}

public extension Graph {
    /// The words of one file, for one use of the function they are in.
    func marks(in file: String, from calls: [Place] = []) -> [CodeMark] { code.filter { $0.place.file == file && $0.calls == calls } }

    /// The place where a value got its name, the one closest to the program's own text first.
    func written(_ node: NodeID) -> CodeMark? {
        code.filter { $0.node == node && $0.kind == .defined }.min { $0.calls.count < $1.calls.count }
    }

    /// What a word holds, for each entry it was worked out for.
    func readings(of mark: CodeMark, in frame: Frame) -> [(path: EntryPath, reading: Reading)] {
        guard let node = mark.node else { return [] }
        return (frame.paths(of: node) ?? [[]]).map { ($0, frame[node, $0]) }
    }

    /// The case a choice took for an entry, by its place in the order they are written. Nil when a
    /// case before could not be settled.
    func taken(_ choice: CodeMark, _ path: EntryPath = [], in frame: Frame) -> Int? {
        guard let node = choice.node, case let .choose(cases, _) = nodes[node].operation else { return nil }
        for index in cases.indices {
            guard case let .known(.flag(holds)) = frame[nodes[node].inputs[index * 2], path] else { return nil }
            if holds { return index }
        }
        return cases.count
    }
}

/// A piece of a line of code, to draw it in color.
public struct CodeWord: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case space, keyword, name, number, text, symbol, comment }

    public let text: String
    /// From 1.
    public let column: Int
    public let kind: Kind
}

public extension ProgramText {
    /// A file of the program line by line, every character in one word.
    func lines(of file: String) -> [[CodeWord]] {
        guard let source = source(of: file) else { return [] }
        // A program that can't be read is still shown, without its colors.
        let found = Dictionary(grouping: (try? tokens(source, file: file)) ?? [], by: \.line)
        return source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated().map { index, line in
            var words: [CodeWord] = [], column = 1
            func add(_ length: Int, _ kind: CodeWord.Kind) {
                guard length > 0 else { return }
                words.append(CodeWord(text: String(line.dropFirst(column - 1).prefix(length)), column: column, kind: kind))
                column += length
            }
            for token in found[index + 1] ?? [] where token.length > 0 {
                add(token.column - column, .space)
                let kind: CodeWord.Kind = switch token.kind {
                case let .word(word): Parser.reserved.contains(word) ? .keyword : .name
                case .number: .number
                case .text: .text
                case .symbol, .end: .symbol
                }
                add(token.length, kind)
            }
            let rest = line.dropFirst(column - 1)
            let space = rest.prefix(while: \.isWhitespace).count
            add(space, .space)
            add(rest.count - space, .comment)
            return words
        }
    }
}

public extension Word {
    /// What a word of the language does, for whoever reads a program.
    static func about(_ name: String) -> Word? { named[name] }
}

public extension Graph {
    /// Any word that is worked out by a node, the outermost first.
    func mark(of node: NodeID) -> CodeMark? { code.filter { $0.node == node }.min { $0.calls.count < $1.calls.count } }
}

extension Graph {
    /// The name of the connection a word stands for, as in `source("weather")`.
    public func connection(of mark: CodeMark) -> String? {
        guard let node = mark.node, case let .source(name, _) = nodes[node].operation else { return nil }
        return name
    }
}
