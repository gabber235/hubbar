/// A shape of one color, as the path of an SVG on a square of `size`.
public struct Drawing: Hashable, Sendable {
    /// Only path commands and numbers, so it can go into an SVG as it is.
    public let path: String
    public let size: Double
    /// How high it is drawn, or as high as the text beside it.
    public let height: Double?

    /// How many numbers each command takes.
    private static let commands: [String: Int] = ["m": 2, "l": 2, "h": 1, "v": 1, "c": 6, "s": 4, "q": 4, "t": 2, "a": 7, "z": 0]

    /// Reads the path first, since a wrong one would only draw nothing.
    init(path: String, size: Double, height: Double?) throws {
        guard path.count <= 20_000 else { throw ProgramError("a drawing is a path of at most 20000 characters, this one has \(path.count)", word: "drawing") }
        var rest = path[...]
        Self.skip(&rest)
        guard rest.first?.lowercased() == "m" else { throw ProgramError("a drawing starts with M, as the d of a path in an SVG does", word: "drawing") }
        while let command = rest.first {
            guard let count = Self.commands[command.lowercased()] else { throw Self.wrong(path, rest, "a command such as M, L, C or Z goes") }
            rest.removeFirst()
            Self.skip(&rest)
            guard count > 0 else { continue }
            repeat {
                for place in 0 ..< count {
                    // The two flags of an arc may be written against what follows them.
                    let isFlag = count == 7 && (place == 3 || place == 4)
                    guard isFlag ? Self.flag(&rest) : Self.number(&rest) else { throw Self.wrong(path, rest, "number \(place + 1) of the \(count) that \(command) takes goes") }
                    Self.skip(&rest)
                }
            } while rest.first.map { !$0.isLetter } ?? false
        }
        (self.path, self.size, self.height) = (path, size, height)
    }

    private static func wrong(_ path: String, _ rest: Substring, _ expected: String) -> ProgramError {
        ProgramError("the path stops making sense at character \(path.distance(from: path.startIndex, to: rest.startIndex) + 1), where \(expected): \(rest.isEmpty ? "it ends there" : "\"\(rest.prefix(12))\"")", word: "drawing")
    }

    private static func skip(_ rest: inout Substring) { rest = rest.drop { $0 == " " || $0 == "," || $0 == "\t" || $0.isNewline } }

    private static func flag(_ rest: inout Substring) -> Bool {
        guard rest.first == "0" || rest.first == "1" else { return false }
        rest.removeFirst()
        return true
    }

    private static func number(_ rest: inout Substring) -> Bool {
        guard let number = rest.prefixMatch(of: /[+\-]?([0-9]+(\.[0-9]*)?|\.[0-9]+)([eE][+\-]?[0-9]+)?/) else { return false }
        rest = rest[number.range.upperBound...]
        return true
    }
}
