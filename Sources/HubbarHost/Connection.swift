import Foundation
import HubbarCore
import HubbarProgram

/// Something outside that a program can read by name. The person sets these up; a program can only
/// ask for one, and never sees an address or a secret.
enum Connection: Sendable {
    /// A JSON document at an address.
    case http(Call)
    /// Several that are read together and come as one reply, each under its name. One that fails
    /// does so alone.
    case each([String: Connection])
    /// Every account of the CLIProxyAPI hubs with exactly what its provider answers, so also what
    /// the rest of hubbar has no word for.
    case hubAccounts([(url: URL, hub: SourceConfig)])
    /// A JSON document on this Mac.
    case file(URL)
}

/// The name each goes by where names tell things apart: its own, and for one that comes after another
/// of that name also its id.
func uniqueNames(_ all: [(name: String, id: String)]) -> [String] {
    var taken: Set<String> = []
    return all.map { one in
        let name = taken.contains(one.name) ? "\(one.name) (\(one.id))" : one.name
        taken.insert(name)
        return name
    }
}

/// What went wrong with a connection, in words that hold no address or secret, as they are recorded.
struct ConnectionProblem: Error {
    let words: String

    init(_ words: String) { self.words = words }

    static let changed = ConnectionProblem("the address changed just now. Look at it again")

    init(_ error: any Error) {
        words = switch error {
        case let error as ConnectionProblem: error.words
        case HubError.unauthorized: "refused the key"
        case let HubError.http(status): "answered with error \(status)"
        case let HubError.upstream(status): "the provider answered with error \(status)"
        case is HubError, is DecodingError: "answered with something that can't be read"
        case let error as URLError where error.code == .timedOut: "took too long to answer"
        case let error as URLError where error.code == .cannotConnectToHost: "nothing answers there"
        case let error as URLError where [.cannotFindHost, .dnsLookupFailed].contains(error.code): "its address can't be found"
        case let error as URLError where [.notConnectedToInternet, .networkConnectionLost].contains(error.code): "this Mac is offline"
        case is URLError: "can't be reached"
        case is KeychainError: "its key can't be read from the Keychain"
        case is KeyMoved: "its key waits for you under Connections: it would go to a new address"
        default: "could not be read"
        }
    }
}

/// Every connection there is, and reading them.
public actor Connections {
    /// Longer than any sensible reply; more is refused, not kept.
    static let largestReply = 4 << 20

    private let config: ConfigStore
    let file: URL
    let keys: BoundKeys
    private let sourceKeys: SourceSecrets
    private let replies: SharedReplies
    private let own: OwnSources?
    /// Read from the Keychain once, and again after a key was refused, each with where it may go.
    private var known: [String: (key: String, address: KeyAddress?)] = [:]
    /// What `own` worked out takes longer than most servers do, so programs share it like a reply.
    private let worked: SharedAnswers<String, JSON>
    /// How the last read of each went, and of each part of one that has several.
    private(set) var last: [String: (at: Date, problem: String?, says: String?)] = [:]

    /// `own` is what hubbar works out itself, which only the app has.
    public init(config: ConfigStore = ConfigStore(), secrets: any SecretStore = LoginKeychain(), replies: SharedReplies = SharedReplies(), own: OwnSources? = nil, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.config = config
        file = config.file.deletingLastPathComponent().appending(path: "connections.json")
        keys = BoundKeys(store: secrets)
        sourceKeys = SourceSecrets(store: secrets)
        self.replies = replies
        self.own = own
        worked = SharedAnswers(clock: clock)
    }

    /// The names a program can ask for, with what each is.
    public func list() throws -> [(name: String, about: String)] {
        try OwnSources.names + all().sorted { $0.key < $1.key }.map { name, connection in
            switch connection {
            case let .success(.http(call)): (name, "JSON from \((try? call.address())?.host() ?? "an address")")
            case let .success(.each(parts)): (name, "one reply with \(parts.keys.sorted().joined(separator: ", "))")
            case let .success(.file(file)): (name, "JSON from the file \(file.lastPathComponent)")
            case .success(.hubAccounts): (name, "the accounts of your hubs, each with provider, usage and resets as the provider answers")
            case let .failure(problem): (name, problem.words)
            }
        }
    }

    /// The reply of a connection, or why there is none. Never throws: a failure is a reading too. One
    /// that somebody got at most `age` seconds ago will do.
    public func read(_ name: String, atMost age: Double = 0) async -> Reply {
        do {
            let all = try all()
            if all[name] == nil, OwnSources.names.contains(where: { $0.name == name }) {
                guard let own else { throw ConnectionProblem("only the running app has this") }
                return try await .reply(worked.answer(name, atMost: age) { try await own.read(name) })
            }
            guard let connection = all[name] else { throw ConnectionProblem("there is no connection called \"\(name)\"\(all.isEmpty ? "" : ". There is: \(all.keys.sorted().joined(separator: " "))")") }
            let reply = try await read(connection.get(), replies.reading(atMost: age))
            note(name, reply)
            return .reply(reply)
        } catch {
            let words = ConnectionProblem(error).words
            last[name] = (Date(), words, nil)
            return .failure(words)
        }
    }

    private func note(_ name: String, _ reply: JSON) {
        last[name] = (Date(), nil, Self.says(reply))
        guard case let .object(parts) = reply else { return }
        for (part, value) in parts { if case let .failed(words) = value { last["\(name).\(part)"] = (Date(), words, nil) } else { last["\(name).\(part)"] = (Date(), nil, Self.says(value)) } }
    }

    /// A reply in a few words: its longest list, counted.
    private static func says(_ reply: JSON) -> String? {
        guard case let .object(fields) = reply else { return nil }
        let lists = fields.compactMap { name, value in if case let .list(items) = value, !items.isEmpty { (name: name, count: items.count) } else { nil } }
        return lists.max { ($0.count, $1.name) < ($1.count, $0.name) }.map { "\($0.count) \($0.name.replacing("_", with: " "))" }
    }

    /// Reads every key from the Keychain again, after one changed.
    func forget() { known = [:] }

    // MARK: What there is

    /// What the sources of `hubbar.json` and `connections.json` hold, by name. One that is written wrong fails
    /// alone.
    private func all() throws -> [String: Result<Connection, ConnectionProblem>] {
        var found = try fromSources().mapValues { Result<Connection, ConnectionProblem>.success($0) }
        for (name, one) in try written() { found[name] = one.flatMap { one in Result { try one.connection(name) }.mapError({ ConnectionProblem($0) }) } }
        return found
    }

    /// `connections.json`, such as
    /// `{"weather": {"url": "https://…/now?city={city}", "headers": {"Authorization": "Bearer {key}"},
    /// "fields": [{"name": "city", "value": "Utrecht"}, {"name": "key", "secret": true}]}}`
    /// or `{"notes": {"file": "~/notes.json"}}` for one on this Mac.
    func written() throws -> [String: Result<WrittenConnection, ConnectionProblem>] {
        try document().mapValues { entry in
            do { return .success(try JSONDecoder().decode(WrittenConnection.self, from: JSONSerialization.data(withJSONObject: entry, options: .fragmentsAllowed))) } catch { return .failure(ConnectionProblem("connections.json: an entry is not written as hubbar knows it")) }
        }
    }

    /// The file as it is, with whatever hubbar does not know in it.
    func document() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        guard let data = try? Data(contentsOf: file), let document = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ConnectionProblem("connections.json can't be read") }
        return document
    }

    /// The sources of `hubbar.json`, so nobody has to enter them twice.
    private func fromSources() throws -> [String: Connection] {
        let sources: [SourceConfig]
        do { sources = try config.load().sources.filter(\.enabled) } catch { throw ConnectionProblem("hubbar.json can't be read") }
        func reachable(_ kind: SourceConfig.Kind) -> [(url: URL, source: SourceConfig)] { sources.filter { $0.kind == kind }.compactMap { source in source.url.map { ($0, source) } } }
        var found: [String: Connection] = [:]
        let machines = reachable(.machine)
        let names = uniqueNames(machines.map { ($0.source.displayName, $0.source.id) })
        if !machines.isEmpty {
            found["machines"] = .each(Dictionary(uniqueKeysWithValues: zip(names, machines.map { url, source in
                // A machine without a token is asked without one.
                .http(Call(url: url.appending(path: "v1/snapshot").absoluteString, headers: ["Authorization": "Bearer {token}"], fields: [
                    .init(name: "token", label: "Token", value: "", key: SourceSecrets.item("token", of: source.id), isOptional: true),
                ]))
            })))
        }
        let hubs = reachable(.cliProxy).map { (url: $0.url, hub: $0.source) }
        if !hubs.isEmpty { found["accounts"] = .hubAccounts(hubs) }
        return found
    }

    // MARK: Reading

    private func read(_ connection: Connection, _ transport: @escaping Transport) async throws -> JSON {
        switch connection {
        case let .http(call):
            let request = try call.request(secrets(of: call))
            let (data, response) = try await transport(request)
            if [401, 403].contains(response.statusCode) {
                for field in call.fields { if let item = field.key { known[item.account] = nil } }
                throw HubError.unauthorized
            }
            guard (200 ..< 300).contains(response.statusCode) else { throw HubError.http(status: response.statusCode) }
            return try Self.json(data)
        case let .each(parts):
            return .object(await together(parts) { try await self.read($0, transport) })
        case let .hubAccounts(hubs): return try await accounts(hubs, transport)
        case let .file(file):
            // On a thread of its own: a file can be on a disk that has to wake up first.
            return try await Task.detached {
                guard let size = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), size.isRegularFile == true else { throw ConnectionProblem("there is no such file") }
                guard size.fileSize ?? 0 <= Self.largestReply else { throw ConnectionProblem("the file is larger than hubbar takes") }
                do { return try Self.json(Data(contentsOf: file)) } catch is DecodingError { throw ConnectionProblem("the file holds no JSON that can be read") }
            }.value
        }
    }

    /// The accounts of every hub in one list, so a program reads one hub and several the same way. A
    /// hub that fails stands in it as a failure under its own name, and alone it fails as a whole.
    private func accounts(_ hubs: [(url: URL, hub: SourceConfig)], _ transport: @escaping Transport) async throws -> JSON {
        var found: [(hub: SourceConfig, api: HubAPI, account: Account)] = [], failed: [(name: String, json: JSON)] = []
        for (url, hub) in hubs {
            do {
                guard let key = try sourceKeys.read("management-key", for: hub) else { throw ConnectionProblem("has no management key") }
                let api = HubAPI(baseURL: url, managementKey: key)
                let (data, response) = try await transport(api.accountsRequest())
                found += try api.decodeAccounts(data, response: response).accounts.map { (hub, api, $0) }
            } catch {
                if hubs.count == 1 { throw error }
                failed.append((hub.displayName, .failed(ConnectionProblem(error).words)))
            }
        }
        let names = uniqueNames(found.map { ($0.account.label, "\($0.account.id)") } + failed.map { ($0.name, "hub") })
        let accounts = await together(Dictionary(zip(names, found), uniquingKeysWith: { first, _ in first })) { hub, api, account in
            var fields: [String: JSON] = ["provider": .text(account.provider.displayName), "hub": .text(hub.displayName)]
            guard let probe = UsageProbe.for(account.provider) else { return .object(fields) }
            fields["usage"] = await self.answer(api, api.usageRequest(probe, account: account.id), transport)
            if let request = api.savedResetsRequest(probe, account: account.id) { fields["resets"] = await self.answer(api, request, transport) }
            return .object(fields)
        }
        return .object(accounts.merging(zip(names.dropFirst(found.count), failed.map(\.json))) { first, _ in first })
    }

    private func answer(_ api: HubAPI, _ request: URLRequest, _ transport: Transport) async -> JSON {
        do {
            let (data, response) = try await transport(request)
            return try Self.json(api.apiCallBody(data, response: response))
        } catch { return .failed(ConnectionProblem(error).words) }
    }

    /// Reads all of them at once. Each that fails is a failure under its own name.
    private func together<Part: Sendable>(_ parts: [String: Part], _ read: @escaping @Sendable (Part) async throws -> JSON) async -> [String: JSON] {
        await withTaskGroup(of: (String, JSON).self) { group in
            for (name, part) in parts {
                group.addTask {
                    do { return (name, try await read(part)) } catch { return (name, .failed(ConnectionProblem(error).words)) }
                }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    /// The keys a call needs, each only when it may go to where the call goes now.
    private func secrets(of call: Call) throws -> [String: String] {
        let url = try call.address(), address = KeyAddress(url)
        return try call.fields.reduce(into: [:]) { found, field in
            guard let item = field.key else { return }
            if let known = known[item.account], known.address == address { return found[field.name] = known.key }
            guard let key = try keys.read(item, for: url) else {
                if field.isOptional { return }
                throw ConnectionProblem("needs its \(field.label)")
            }
            known[item.account] = (key, address)
            found[field.name] = key
        }
    }

    private static func json(_ data: Data) throws -> JSON {
        guard data.count <= largestReply else { throw ConnectionProblem("answered with more than hubbar takes") }
        return try JSONDecoder().decode(JSON.self, from: data)
    }
}
