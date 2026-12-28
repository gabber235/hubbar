import Foundation
import HubbarCore

/// What `connections.json` holds, as the window and `hubbarctl` show and change it.
extension Connections {
    private static let prefix = "connection:"

    /// Every connection the person or an agent wrote, by name.
    func shown() throws -> [ConnectionShown] {
        try written().sorted { $0.key < $1.key }.map { name, written in
            switch written {
            case let .failure(problem):
                var part = ConnectionShown.Part(id: Self.prefix + name, title: name.capitalizedFirst)
                part.problem = problem.words
                return ConnectionShown(id: Self.prefix + name, title: part.title, names: [name], parts: [part])
            case let .success(one):
                let title = one.title ?? name.capitalizedFirst
                let parts = one.each.map { each in each.sorted { $0.key < $1.key }.map { part($0.value, "\(name).\($0.key)", $0.value.title ?? $0.key.capitalizedFirst) } } ?? [part(one, name, title)]
                return ConnectionShown(id: Self.prefix + name, title: title, names: [name], parts: parts)
            }
        }
    }

    private func part(_ one: WrittenConnection, _ name: String, _ title: String) -> ConnectionShown.Part {
        var part = ConnectionShown.Part(id: Self.prefix + name, title: title)
        do {
            let connection = try one.connection(name)
            guard case let .http(call) = connection else {
                if case let .file(file) = connection { part.place = NSString(string: file.path).abbreviatingWithTildeInPath }
                return status(of: name, in: part)
            }
            part.fields = try one.allFields.map { field in
                var shown = ConnectionShown.Field(
                    id: field.name, label: field.words, input: field.isSecret ? .secret : field.choices == nil ? .text : .choice, value: field.value ?? "",
                    isSet: field.isSecret ? try keys.has(WrittenConnection.item(field.name, of: name)) : nil, isRequired: field.optional != true
                )
                shown.choices = (field.choices ?? []).map { .init(value: $0.value, label: $0.label) }
                shown.help = field.help.flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil }
                return shown
            }
            part.missing = part.fields.filter { $0.isRequired && !$0.isSet }.map(\.label)
            guard call.missing.isEmpty else { return part }
            let url = try call.address()
            part.place = KeyAddress(url)?.description
            for field in call.fields {
                guard let item = field.key, try keys.has(item) else { continue }
                do { try keys.check(item, for: url) } catch let moved as KeyMoved { if !part.moves.contains(.init(moved)) { part.moves.append(.init(moved)) } }
            }
        } catch { part.problem = ConnectionProblem(error).words }
        return status(of: name, in: part)
    }

    private func status(of name: String, in part: ConnectionShown.Part) -> ConnectionShown.Part {
        guard part.problem == nil, !part.isWaiting, let last = last[name] else { return part }
        var part = part
        (part.readAt, part.problem) = (last.problem == nil ? last.at : nil, last.problem?.capitalizedFirst)
        part.says = last.says
        return part
    }

    // MARK: Changing

    /// Where a part is written in the file: its name, and for one of an `each` also that one's.
    private func find(_ id: String) throws -> (path: [String], one: WrittenConnection) {
        for (name, written) in try written() {
            guard let one = try? written.get() else { continue }
            if id == Self.prefix + name { return ([name], one) }
            for (part, inner) in one.each ?? [:] where id == "\(Self.prefix)\(name).\(part)" { return ([name, "each", part], inner) }
        }
        throw ConnectionProblem("there is no such connection")
    }

    /// Fills in fields of a connection. A key given along may go to where the connection asks after the
    /// change; one that is kept may only when the person made the change.
    func save(_ id: String, _ values: [String: String], secrets: [String: String], by who: HubbarEngine.Editor) throws {
        let (path, one) = try find(id), name = String(id.dropFirst(Self.prefix.count))
        for (field, value) in values {
            guard let known = one.allFields.first(where: { $0.name == field }) else { throw ConnectionProblem("has no field \"\(field)\"\(Self.known(one))") }
            guard !known.isSecret else { throw ConnectionProblem("\(known.words) is a key. Give it with: hubbarctl secret") }
            if let choices = known.choices, !value.isEmpty, !choices.contains(where: { $0.value == value }) { throw ConnectionProblem("\(known.words) is one of: \(choices.map(\.value).joined(separator: " "))") }
        }
        for field in secrets.keys where one.allFields.first(where: { $0.name == field })?.isSecret != true { throw ConnectionProblem("has no key \"\(field)\"\(Self.known(one))") }

        let following = who == .person ? Self.address(one, name).map { before in Self.kept(one, name).filter { (try? keys.mayGo($0, to: before)) == true } } ?? [] : []
        let before = Self.address(one, name).flatMap(KeyAddress.init)
        if !values.isEmpty {
            try edit { document in
                Self.change(&document, path[...]) { entry in
                    entry["fields"] = (entry["fields"] as? [[String: Any]] ?? []).map { field in
                        guard let name = field["name"] as? String, let value = values[name] else { return field }
                        return field.merging(["value": value]) { $1 }
                    }
                }
            }
        }
        defer { forget() }
        guard case let .http(call) = try find(id).one.connection(name) else { return }
        // The key goes in only once it is known where it may be sent.
        let url = try secrets.isEmpty ? try? call.address() : call.address()
        guard let url else { return }
        for (field, key) in secrets { try keys.write(key, to: WrittenConnection.item(field, of: name), for: url) }
        // A person who changes the address means the keys to go along that could go to the old one. Saving
        // something else is no answer for a key that waits.
        if KeyAddress(url) != before { for item in following { try keys.allow(item, at: url) } }
    }

    private static func kept(_ one: WrittenConnection, _ name: String) -> [KeychainItem] { one.allFields.filter(\.isSecret).map { WrittenConnection.item($0.name, of: name) } }

    private static func address(_ one: WrittenConnection, _ name: String) -> URL? {
        guard case let .http(call)? = try? one.connection(name) else { return nil }
        return try? call.address()
    }

    private static func known(_ one: WrittenConnection) -> String { one.allFields.isEmpty ? ". It has none to fill in" : ". There is: \(one.allFields.map(\.name).joined(separator: " "))" }

    /// Lets the keys of a connection go to `address`, if that is still where it asks. Only the person can
    /// say so.
    func allow(_ id: String, at address: String) throws {
        guard case let .http(call) = try find(id).one.connection(String(id.dropFirst(Self.prefix.count))) else { return }
        let url = try call.address()
        guard KeyAddress(url)?.description == address else { throw ConnectionProblem.changed }
        for case let item? in call.fields.map(\.key) where try keys.has(item) { try keys.allow(item, at: url) }
        forget()
    }

    /// Takes a connection out of the file, and its keys out of the Keychain.
    func remove(_ id: String) throws {
        let name = String(id.dropFirst(Self.prefix.count))
        // One that is written wrong can go too. What keys it had can't be told.
        guard let (path, one) = try? find(id) else {
            guard try document()[name] != nil else { throw ConnectionProblem("there is no such connection") }
            try edit { $0[name] = nil }
            return forget()
        }
        try edit { document in
            if path.count == 1 { document[path[0]] = nil } else { Self.change(&document, path.dropLast()) { $0[path[path.count - 1]] = nil } }
        }
        func forgetKeys(_ one: WrittenConnection, _ name: String) throws {
            for field in one.allFields where field.isSecret { try keys.delete(WrittenConnection.item(field.name, of: name)) }
            for (part, inner) in one.each ?? [:] { try forgetKeys(inner, "\(name).\(part)") }
        }
        try forgetKeys(one, name)
        forget()
    }

    private static func change(_ object: inout [String: Any], _ path: ArraySlice<String>, _ body: (inout [String: Any]) -> Void) {
        guard let first = path.first else { return body(&object) }
        var inner = object[first] as? [String: Any] ?? [:]
        change(&inner, path.dropFirst(), body)
        object[first] = inner
    }

    private func edit(_ change: (inout [String: Any]) -> Void) throws {
        var document = try document()
        change(&document)
        let data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        // Through a link, so a file from a dotfiles repo stays linked.
        try data.write(to: file.resolvingSymlinksInPath(), options: .atomic)
    }
}
