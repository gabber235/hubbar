import Foundation
import HubbarCore
import HubbarProgram

/// What programs may have done outside, and doing it. Only the person's `actions.json` allows
/// something: a program names an action and its arguments, never an address or a secret.
public actor Actions {
    /// One action, such as
    /// `{"machine.restart": {"programs": ["machines"], "url": "https://…/{machine}/restart", "method": "POST",
    /// "headers": {"Authorization": "Bearer {secret}"}, "only": {"machine": ["Forge"]}, "ask": "Restart {machine}?"}}`.
    /// `{secret}` is the password of the Keychain item `action:machine.restart` of hubbar's service.
    struct Grant: Decodable {
        /// The programs that may ask for it.
        let programs: [String]
        /// Left out for what hubbar does itself: `copy` and `open`.
        let url: String?
        let method: String?
        let headers: [String: String]?
        let body: JSON?
        /// The values an argument may have. Any when it is not named here.
        let only: [String: [String]]?
        /// The question before it is done. It always asks, unless this is false.
        let ask: Ask?

        var needsKey: Bool { (headers ?? [:]).values.contains { $0.contains("{secret}") } }

        enum Ask: Decodable, Equatable {
            case never, words(String)

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let words = try? container.decode(String.self) { self = .words(words) } else if try container.decode(Bool.self) == false { self = .never } else {
                    throw ConnectionProblem("ask is a question, or false")
                }
            }
        }
    }

    /// What hubbar can do itself, once allowed.
    public struct Own: Sendable {
        let copy: @MainActor @Sendable (String) -> Void
        let open: @MainActor @Sendable (URL) -> Void

        public init(copy: @escaping @MainActor @Sendable (String) -> Void, open: @escaping @MainActor @Sendable (URL) -> Void) {
            self.copy = copy
            self.open = open
        }
    }

    private static let own = ["copy": "text", "open": "url"]

    private let file: URL
    private let keys: BoundKeys
    private let transport: Transport
    private let does: Own?

    public init(file: URL = ProgramStore.home.appending(path: ".config/hubbar/actions.json"), secrets: any SecretStore = LoginKeychain(), transport: @escaping Transport = URLSession.shared.transport, own: Own? = nil) {
        self.file = file
        keys = BoundKeys(store: secrets)
        self.transport = transport
        does = own
    }

    /// Every action that is allowed, with who may ask for it.
    public func list() throws -> [(name: String, about: String)] {
        try grants().sorted { $0.key < $1.key }.map { name, grant in
            let where_ = grant.url.flatMap { URL(string: Self.filled($0) { _ in "x" })?.host() }.map { "asks \($0)" } ?? "done by hubbar"
            let only = (grant.only ?? [:]).sorted { $0.key < $1.key }.map { ", only for \($0.key) \($0.value.joined(separator: " or "))" }.joined()
            return (name, "\(where_), for \(grant.programs.joined(separator: " "))\(only)\(grant.ask == .never ? ", without asking you" : ", asks you first")")
        }
    }

    public func permit(_ program: String, _ request: Request) -> Permit {
        do {
            let grant = try grant(program, request)
            switch grant.ask {
            case .never: return .allowed
            case let .words(words): return .ask(Self.filled(words) { request.arguments[$0] ?? "{\($0)}" })
            case nil: return .ask("Do \(request)?")
            }
        } catch { return .refused(ConnectionProblem(error).words) }
    }

    /// Does it, and gives what was answered. Looks again whether it is allowed.
    public func carryOut(_ program: String, _ request: Request) async -> Reply {
        do {
            let grant = try grant(program, request)
            if Self.own[request.action] != nil { return try await doOwn(request) }
            // Who is asked is known before the key is.
            let url = try Self.call(grant, request, secret: nil).url
            let (data, response) = try await transport(try Self.call(grant, request, secret: url.flatMap { try secret(request.action, for: grant, at: $0) }))
            if [401, 403].contains(response.statusCode) { throw HubError.unauthorized }
            guard (200 ..< 300).contains(response.statusCode) else { throw HubError.http(status: response.statusCode) }
            guard data.count <= Connections.largestReply else { return .reply(.flag(true)) }
            return .reply((try? JSONDecoder().decode(JSON.self, from: data)) ?? (data.isEmpty ? .flag(true) : .text(String(decoding: data.prefix(1000), as: UTF8.self))))
        } catch { return .failure(ConnectionProblem(error).words) }
    }

    // MARK: What is allowed

    private func grants() throws -> [String: Grant] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        do { return try JSONDecoder().decode([String: Grant].self, from: Data(contentsOf: file)) } catch { throw ConnectionProblem("actions.json can't be read") }
    }

    private func grant(_ program: String, _ request: Request) throws -> Grant {
        guard let grant = try grants()[request.action], grant.programs.contains(program) else {
            throw ConnectionProblem("you have not allowed \"\(program)\" to do \(request.action). That is written in actions.json")
        }
        for (name, values) in grant.only ?? [:] {
            guard let value = request.arguments[name], values.contains(value) else { throw ConnectionProblem("\(request.action) is not allowed for this \(name)") }
        }
        return grant
    }

    // MARK: Doing it

    private func doOwn(_ request: Request) async throws -> Reply {
        guard let does, let name = Self.own[request.action], let value = request.arguments[name] else { throw ConnectionProblem("\(request.action) needs \(Self.own[request.action] ?? "more"):") }
        if request.action == "open" {
            guard let url = URL(string: value), url.scheme?.lowercased() == "https", url.host() != nil else { throw ConnectionProblem("only opens addresses that start with https") }
            await does.open(url)
        } else { await does.copy(value) }
        return .reply(.flag(true))
    }

    private func secret(_ action: String, for grant: Grant, at url: URL) throws -> String? {
        guard grant.needsKey else { return nil }
        guard let secret = try keys.read(Self.item(action), for: url) else { throw ConnectionProblem("has no key in the Keychain") }
        return secret
    }

    private static func item(_ action: String) -> KeychainItem { .ofHubbar("action:\(action)") }

    // MARK: Their keys

    private static let prefix = "action:"

    /// The actions that send a key, to show beside the connections.
    func shown() throws -> [ConnectionShown] {
        try grants().filter(\.value.needsKey).sorted { $0.key < $1.key }.map { name, grant in
            var part = ConnectionShown.Part(id: Self.prefix + name, title: name)
            part.canRemove = false
            part.fields = [.init(id: "secret", label: "Key", input: .secret, isSet: try keys.has(Self.item(name)), isRequired: true)]
            if !part.fields[0].isSet { part.missing = ["Key"] }
            if let url = Self.address(of: grant) {
                part.place = KeyAddress(url)?.description
                if part.missing.isEmpty { do { try keys.check(Self.item(name), for: url) } catch let moved as KeyMoved { part.moves = [.init(moved)] } }
            } else { part.problem = "actions.json: its url needs a fixed address" }
            return ConnectionShown(id: Self.prefix + name, title: name, names: [], parts: [part])
        }
    }

    func save(_ id: String, key: String) throws {
        guard let url = try address(id) else { throw ConnectionProblem("there is no such action") }
        try keys.write(key, to: Self.item(String(id.dropFirst(Self.prefix.count))), for: url)
    }

    func allow(_ id: String, at address: String) throws {
        guard let url = try self.address(id), KeyAddress(url)?.description == address else { throw ConnectionProblem.changed }
        try keys.allow(Self.item(String(id.dropFirst(Self.prefix.count))), at: url)
    }

    private func address(_ id: String) throws -> URL? { try grants()[String(id.dropFirst(Self.prefix.count))].flatMap(Self.address) }

    /// Who is asked is written before the first argument.
    private static func address(of grant: Grant) -> URL? { grant.url.flatMap { URL(string: String($0.prefix { $0 != "{" })) }.flatMap { KeyAddress($0) == nil ? nil : $0 } }

    /// The call as the person wrote it, with the program's arguments in its places. An argument is
    /// one part of the path or query and can't become more, nor change who is asked.
    static func call(_ grant: Grant, _ request: Request, secret: String?) throws -> URLRequest {
        guard let written = grant.url else { throw ConnectionProblem("\(request.action) has no url in actions.json") }
        func argument(_ name: String) throws -> String {
            guard let value = request.arguments[name] else { throw ConnectionProblem("\(request.action) needs \(name):") }
            return value
        }
        let address = try filled(written) { name in
            let value = try argument(name)
            // An empty part would name what is around it: all machines instead of one.
            guard !["", ".", ".."].contains(value), let safe = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_.~")).intersection(.init(charactersIn: "\u{0}" ... "\u{7f}"))) else { throw ConnectionProblem(value.isEmpty ? "\(name) is empty" : "\(name) can't be part of an address") }
            return safe
        }
        // Who is asked is written before the first argument.
        let fixed = URLComponents(string: String(written.prefix { $0 != "{" }))
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host(), fixed?.host == host, fixed?.port == url.port, fixed?.path.isEmpty == false || !written.contains("{") else {
            throw ConnectionProblem("actions.json: the url of \(request.action) needs a fixed address, with arguments only after it")
        }
        var call = URLRequest(url: url, timeoutInterval: 30)
        call.httpMethod = grant.method ?? "POST"
        for (name, value) in grant.headers ?? [:] { call.setValue(value.replacing("{secret}", with: secret ?? ""), forHTTPHeaderField: name) }
        if let body = grant.body {
            call.httpBody = try JSONEncoder().encode(try fill(body, argument))
            if call.value(forHTTPHeaderField: "Content-Type") == nil { call.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        }
        return call
    }

    private static func fill(_ json: JSON, _ argument: (String) throws -> String) throws -> JSON {
        switch json {
        case let .text(text): .text(try filled(text, argument))
        case let .list(items): .list(try items.map { try fill($0, argument) })
        case let .object(fields): .object(try fields.mapValues { try fill($0, argument) })
        default: json
        }
    }

    /// `text` with every `{name}` replaced. What is put in is not looked at again.
    private static func filled(_ text: String, _ value: (String) throws -> String) rethrows -> String {
        var result = "", rest = Substring(text)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            result += rest[..<open]
            result += try value(String(rest[rest.index(after: open) ..< close]))
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }
}
