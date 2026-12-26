import Foundation

/// A reply of something outside, before a program reads anything out of it.
public enum JSON: Hashable, Sendable {
    case null
    case flag(Bool)
    case number(Double)
    case text(String)
    case list([JSON])
    case object([String: JSON])
    /// A part that could not be fetched while the rest could, such as one machine of several.
    /// Written as `{"$failed": "why"}`.
    case failed(String)

    var kindName: String {
        switch self {
        case .null: "nothing"
        case .flag: "true or false"
        case .number: "a number"
        case .text: "text"
        case .list: "a list"
        case .object: "an object"
        case .failed: "a failure"
        }
    }
}

extension JSON: Codable {
    private static let failure = "$failed"

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let flag = try? container.decode(Bool.self) {
            self = .flag(flag)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let text = try? container.decode(String.self) {
            self = .text(text)
        } else if let list = try? container.decode([JSON].self) {
            self = .list(list)
        } else {
            let fields = try container.decode([String: JSON].self)
            if fields.count == 1, case let .text(problem)? = fields[Self.failure] { self = .failed(problem) } else { self = .object(fields) }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .flag(flag): try container.encode(flag)
        case let .number(number): try container.encode(number)
        case let .text(text): try container.encode(text)
        case let .list(list): try container.encode(list)
        case let .object(fields): try container.encode(fields)
        case let .failed(problem): try container.encode([Self.failure: problem])
        }
    }
}
