import Foundation
import HubbarCore

/// One entry of `connections.json`: an address, a file or several together, and the fields that
/// whoever wrote it wants filled in.
struct WrittenConnection: Decodable {
    let title: String?
    let url: String?
    let file: String?
    let headers: [String: String]?
    let fields: [Field]?
    let each: [String: WrittenConnection]?

    struct Field: Decodable {
        let name: String
        let label: String?
        let value: String?
        let choices: [Choice]?
        /// Its value is in the Keychain and never in the file.
        let secret: Bool?
        let optional: Bool?
        let help: URL?

        var isSecret: Bool { secret == true }
        var words: String { label ?? (name == "secret" ? "Key" : name.replacing("-", with: " ").replacing("_", with: " ").capitalizedFirst) }

        struct Choice: Decodable {
            let value: String
            let label: String

            private enum Keys: CodingKey { case value, label }

            init(from decoder: any Decoder) throws {
                if let word = try? decoder.singleValueContainer().decode(String.self) { (value, label) = (word, word.capitalizedFirst) } else {
                    let container = try decoder.container(keyedBy: Keys.self)
                    value = try container.decode(String.self, forKey: .value)
                    label = try container.decodeIfPresent(String.self, forKey: .label) ?? value
                }
            }
        }
    }

    /// Its fields, with one for the `{secret}` nobody has to declare.
    var allFields: [Field] {
        let declared = fields ?? []
        guard !declared.contains(where: { $0.name == "secret" }), ([url ?? ""] + (headers ?? [:]).values).contains(where: { $0.contains("{secret}") }) else { return declared }
        return declared + [Field(name: "secret", label: nil, value: nil, choices: nil, secret: true, optional: nil, help: nil)]
    }

    /// The Keychain item of a secret field.
    static func item(_ field: String, of name: String) -> KeychainItem { .ofHubbar(field == "secret" ? "connection:\(name)" : "connection:\(name):\(field)") }

    /// What it reads, or what is wrong with how it is written.
    func connection(_ name: String) throws -> Connection {
        func wrong(_ words: String) -> ConnectionProblem { ConnectionProblem("connections.json: \"\(name)\" \(words)") }
        guard [url, file].compactMap(\.self).count + (each == nil ? 0 : 1) == 1 else { throw wrong("needs one of: a url starting with http, a file, or each") }
        if let each { return .each(Dictionary(uniqueKeysWithValues: try each.map { ($0.key, try $0.value.connection("\(name).\($0.key)")) })) }
        if let file {
            let path = NSString(string: file).expandingTildeInPath
            guard path.hasPrefix("/") else { throw wrong("needs the whole path of its file") }
            return .file(URL(filePath: path))
        }
        let fields = allFields
        guard Set(fields.map(\.name)).count == fields.count, fields.allSatisfy({ !$0.name.isEmpty && $0.name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) } }) else {
            throw wrong("needs a name of its own for every field, of letters, numbers, - and _")
        }
        if let open = fields.first(where: { $0.isSecret && $0.value != nil }) { throw wrong("has the key \"\(open.name)\" in the file. Take it out and give it with: hubbarctl secret \(name) \(open.name)") }
        return .http(Call(url: url ?? "", headers: headers ?? [:], fields: fields.map { field in
            .init(name: field.name, label: field.words, value: field.value ?? "", key: field.isSecret ? Self.item(field.name, of: name) : nil, isOptional: field.optional == true)
        }))
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// One address to read, with places like `{city}` that its fields fill in.
struct Call: Sendable {
    struct Field: Sendable {
        let name: String
        let label: String
        let value: String
        /// Set for a secret.
        let key: KeychainItem?
        let isOptional: Bool
    }

    let url: String
    let headers: [String: String]
    let fields: [Field]

    /// The labels of plain fields that still have to be filled in.
    var missing: [String] { fields.filter { $0.key == nil && !$0.isOptional && $0.value.isEmpty }.map(\.label) }

    /// Where it goes, with every secret left out. Keys are allowed for this address.
    func address() throws -> URL {
        if let first = missing.first { throw ConnectionProblem("needs its \(first)") }
        return try address { _ in "x" }
    }

    /// The request with `keys` filled in, by field. A header whose key is left open is not sent.
    func request(_ keys: [String: String]) throws -> URLRequest {
        let url = try address { keys[$0] ?? "" }
        guard KeyAddress(url) == KeyAddress(try address()) else { throw ConnectionProblem("a key can't be part of who is asked") }
        var request = URLRequest(url: url, timeoutInterval: 8)
        for (name, value) in headers {
            var isOpen = false
            let filled = try fill(value) { field in
                let given = field.key == nil ? field.value : keys[field.name] ?? ""
                if given.isEmpty { isOpen = true }
                return given
            }
            if !isOpen { request.setValue(filled, forHTTPHeaderField: name) }
        }
        return request
    }

    private func address(_ key: (String) -> String) throws -> URL {
        let filled = try fill(url) { field in
            // A field at the very start is the address itself. Anywhere else it is one part and can't become more.
            if field.key == nil, url.hasPrefix("{\(field.name)}") , field.value.contains("://") { return field.value.trimmingSuffix("/") }
            return (field.key == nil ? field.value : key(field.name)).addingPercentEncoding(withAllowedCharacters: Self.plain) ?? ""
        }
        guard let url = URL(string: filled), KeyAddress(url) != nil else { throw ConnectionProblem("needs a url starting with http") }
        return url
    }

    private static let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")

    private func fill(_ text: String, _ value: (Field) throws -> String) throws -> String {
        var result = "", rest = Substring(text)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            let name = rest[rest.index(after: open) ..< close]
            guard let field = fields.first(where: { $0.name == name }) else { throw ConnectionProblem("uses {\(name)}, and has no field of that name") }
            result += try rest[..<open] + value(field)
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }
}

private extension String {
    func trimmingSuffix(_ end: String) -> String { hasSuffix(end) ? String(dropLast(end.count)) : self }
}
