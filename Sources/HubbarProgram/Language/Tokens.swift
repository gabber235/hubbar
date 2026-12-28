struct Token: Equatable {
    enum Kind: Equatable { case word(String), number(Double), text(String), symbol(String), end }

    let kind: Kind
    let line: Int
    let column: Int
    let length: Int

    func place(in file: String) -> Place { Place(file: file, line: line, column: column, length: length) }
}

private let symbols = ["==", "!=", "<=", ">=", "(", ")", "{", "}", "[", "]", ",", ":", ".", "=", "<", ">", "+", "-", "*", "/"]
private let units: [Character: Double] = ["s": 1, "m": 60, "h": 3600, "d": 86400]

func tokens(_ text: String, file: String) throws -> [Token] {
    var found: [Token] = []
    for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
        var rest = line
        while let first = rest.first {
            let column = line.distance(from: line.startIndex, to: rest.startIndex) + 1
            func add(_ kind: Token.Kind) { found.append(Token(kind: kind, line: index + 1, column: column, length: line.distance(from: line.startIndex, to: rest.startIndex) + 1 - column)) }
            func fail(_ problem: String) -> ProgramError { ProgramError(problem, at: "\(file):\(index + 1):\(column)") }

            if first.isWhitespace {
                rest = rest.dropFirst()
            } else if rest.hasPrefix("//") {
                break
            } else if first == "\"" {
                guard let (body, after) = quoted(rest.dropFirst()) else { throw fail("this text never closes") }
                rest = after
                add(.text(body))
            } else if first.isASCII, first.isNumber {
                let digits = rest.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
                rest = rest.dropFirst(digits.count)
                guard var number = Double(digits) else { throw fail("\"\(digits)\" is not a number") }
                let suffix = rest.prefix { $0.isLetter || $0 == "_" }
                if let unit = suffix.first {
                    guard suffix.count == 1, let seconds = units[unit] else { throw fail("no unit \"\(suffix)\". Units: s m h d") }
                    number *= seconds
                    rest = rest.dropFirst()
                }
                add(.number(number))
            } else if first.isLetter {
                let word = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                rest = rest.dropFirst(word.count)
                add(.word(String(word)))
            } else if let symbol = symbols.first(where: rest.hasPrefix) {
                rest = rest.dropFirst(symbol.count)
                add(.symbol(symbol))
            } else {
                throw fail("\"\(first)\" means nothing here")
            }
        }
    }
    found.append(Token(kind: .end, line: found.last?.line ?? 1, column: (found.last?.column ?? 0) + 1, length: 0))
    return found
}

/// The text up to its closing quote, and what follows. `\"` and `\\` stand for themselves.
private func quoted(_ text: Substring) -> (String, Substring)? {
    var body = "", rest = text
    while let next = rest.popFirst() {
        if next == "\"" { return (body, rest) }
        if next == "\\", let escaped = rest.first, escaped == "\"" || escaped == "\\" {
            body.append(escaped)
            rest = rest.dropFirst()
        } else {
            body.append(next)
        }
    }
    return nil
}
