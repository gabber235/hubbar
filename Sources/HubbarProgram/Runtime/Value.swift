import Foundation

/// What a node can hold.
public enum Value: Hashable, Sendable {
    case number(Double)
    case text(String)
    case flag(Bool)
    case reply(JSON)
    /// Named parts of a reply, in order, for a `for` to go over.
    case entries([Entry])
    /// What a `for` gave, one row per entry.
    case rows([Row])
    /// Readings over time, oldest first.
    case series([Sample])
    case view(View)
    case request(Request)
    case message(Message)

    public indirect enum Kind: Hashable, Sendable {
        case number, text, flag, reply, entries, series, view, request, message
        case rows([String: Kind])

        var name: String {
            switch self {
            case .number: "number"
            case .text: "text"
            case .flag: "true or false"
            case .reply: "reply"
            case .entries: "list"
            case .series: "history"
            case .view: "view"
            case .request: "request"
            case .message: "message"
            case let .rows(fields): "rows of \(fields.keys.sorted().joined(separator: ", "))"
            }
        }
    }

    /// The kind of a value a program can write down.
    var kind: Kind {
        switch self {
        case .number: .number
        case .text: .text
        case .flag: .flag
        case .reply: .reply
        case .entries: .entries
        case .rows: .rows([:])
        case .series: .series
        case .view: .view
        case .request: .request
        case .message: .message
        }
    }

    /// The value in full, to tell two apart. `description` rounds for people.
    var exact: String {
        if case let .number(number) = self { return "\(number)" }
        return "\(kind) \(self)"
    }
}

public struct Entry: Hashable, Sendable {
    public let key: String
    let item: JSON
}

/// Something to tell the person, for as long as it is due.
public struct Message: Hashable, Sendable {
    public let title: String
    public let body: String
    public let isDue: Bool
}

/// What a `for` gave for one entry. A field that is not known stays so, next to the others.
public struct Row: Hashable, Sendable {
    public let key: String
    public let fields: [String: Reading]
}

public struct Sample: Hashable, Sendable, Codable {
    public let at: Double
    public let value: Double
}

/// What a node holds at one moment. Missing and failed stay apart all the way to the screen, and
/// neither ever turns into zero or false on its own.
public enum Reading: Hashable, Sendable {
    case known(Value)
    /// The source answered, or has not been asked yet, and said nothing about this.
    case missing(String)
    /// Asking failed, or the answer was not what the program expects.
    case failed(String)

    public var value: Value? {
        if case let .known(value) = self { return value }
        return nil
    }
}

extension Value: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .number(number): plain(number)
        case let .text(text): "\"\(text)\""
        case let .flag(flag): flag ? "true" : "false"
        case let .reply(reply): "reply (\(reply.kindName))"
        case let .entries(entries): "list (\(entries.map(\.key).joined(separator: ", ")))"
        case let .rows(rows): "rows (\(rows.map(\.key).joined(separator: ", ")))"
        case let .series(samples): "history (\(samples.count) readings\(samples.last.map { ", last \(plain($0.value))" } ?? ""))"
        case let .view(view): view.description
        case let .request(request): request.description
        case let .message(message): message.isDue ? "message \"\(message.title)\": \(message.body)" : "no message"
        }
    }
}

extension Reading: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .known(value): value.description
        case let .missing(reason): "MISSING \(reason)"
        case let .failed(reason): "FAILED \(reason)"
        }
    }
}

/// A number without locale, so a recording reads the same on every Mac.
func plain(_ number: Double) -> String { decimals(number, atMost: 2) }

private func decimals(_ number: Double, atMost digits: Int) -> String {
    let scale = pow(10, Double(digits))
    let rounded = (number * scale).rounded() / scale
    return rounded == rounded.rounded() && abs(rounded) < 1e15 ? String(Int64(rounded)) : String(rounded)
}

private func decimals(_ number: Double, exactly digits: Int) -> String {
    guard abs(number) < 1e13 else { return plain(number) }
    let scale = Int64(pow(10, Double(digits))), whole = Int64((abs(number) * Double(scale)).rounded())
    let rest = String(whole % scale)
    return (number < 0 && whole > 0 ? "-" : "") + "\(whole / scale)." + String(repeating: "0", count: digits - rest.count) + rest
}

/// A moment in words that are the same on every Mac, so without its locale.
private func date(_ time: Double, _ hole: Template.Hole, in calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.hour, .minute, .weekday, .day, .month], from: Date(timeIntervalSince1970: time))
    switch hole {
    case .weekday: return ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][(parts.weekday ?? 1) - 1]
    case .date: return "\(parts.day ?? 0) " + ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][(parts.month ?? 1) - 1]
    default:
        func two(_ number: Int?) -> String { (number ?? 0) < 10 ? "0\(number ?? 0)" : "\(number ?? 0)" }
        return "\(two(parts.hour)):\(two(parts.minute))"
    }
}

private func grouped(_ text: String) -> String {
    let sign = text.hasPrefix("-") ? "-" : ""
    let parts = text.drop { $0 == "-" }.split(separator: ".", maxSplits: 1)
    guard !text.contains("e"), let whole = parts.first else { return text }
    var out = ""
    for (offset, digit) in whole.enumerated() {
        if offset > 0, (whole.count - offset) % 3 == 0 { out.append(",") }
        out.append(digit)
    }
    return sign + out + (parts.count > 1 ? "." + parts[1] : "")
}

func duration(_ seconds: Double) -> String {
    guard seconds >= 60 else { return "<1m" }
    guard seconds < 86400 * 3650 else { return "years" }
    let minutes = Int(seconds) / 60
    if minutes < 60 { return "\(minutes)m" }
    if minutes < 48 * 60 { return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m" }
    let hours = minutes / 60
    return hours % 24 == 0 ? "\(hours / 24)d" : "\(hours / 24)d \(hours % 24)h"
}

private func bytes(_ count: Double) -> String {
    let units = ["B", "KB", "MB", "GB", "TB", "PB"]
    var value = abs(count), unit = 0
    while value >= 999.5, unit < units.count - 1 { (value, unit) = (value / 1000, unit + 1) }
    return (count < 0 ? "-" : "") + decimals(value, atMost: unit > 0 && value < 9.95 ? 1 : 0) + " " + units[unit]
}

/// A text with holes that values are written in.
struct Template: Hashable, Sendable {
    enum Hole: String, CaseIterable {
        case value = "{}", whole = "{0}", tenths = "{1}", hundredths = "{2}", duration = "{duration}", bytes = "{bytes}", clock = "{clock}", weekday = "{weekday}", date = "{date}"
    }
    enum Piece { case text(String), hole(Hole) }

    let text: String

    init(_ text: String) { self.text = text }

    var pieces: [Piece] {
        var pieces: [Piece] = []
        var plain = ""
        var rest = Substring(text)
        while let first = rest.first {
            if let hole = Hole.allCases.first(where: { rest.hasPrefix($0.rawValue) }) {
                pieces += [.text(plain), .hole(hole)]
                plain = ""
                rest = rest.dropFirst(hole.rawValue.count)
            } else {
                plain.append(first)
                rest = rest.dropFirst()
            }
        }
        return pieces + [.text(plain)]
    }

    var holes: [Hole] { pieces.compactMap { if case let .hole(hole) = $0 { hole } else { nil } } }

    func written(with values: [Value], in calendar: Calendar) -> String {
        var values = values[...]
        return pieces.map { piece in
            guard case let .hole(hole) = piece else { if case let .text(text) = piece { return text } else { return "" } }
            switch (values.popFirst(), hole) {
            case let (.text(text)?, _): return text
            case let (.number(number)?, .value): return grouped(plain(number))
            case let (.number(number)?, .whole): return grouped(decimals(number, atMost: 0))
            case let (.number(number)?, .tenths): return grouped(decimals(number, atMost: 1))
            case let (.number(number)?, .hundredths): return grouped(decimals(number, exactly: 2))
            case let (.number(number)?, .duration): return HubbarProgram.duration(number)
            case let (.number(number)?, .bytes): return HubbarProgram.bytes(number)
            case let (.number(number)?, .clock), let (.number(number)?, .weekday), let (.number(number)?, .date): return HubbarProgram.date(number, hole, in: calendar)
            default: return ""
            }
        }.joined()
    }
}
