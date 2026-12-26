import Foundation
import HubbarCore
import HubbarProgram

/// Something outside that a program can read by name. The person sets these up; a program can only
/// ask for one, and never sees an address or a secret.
enum Connection: Sendable {
    /// A JSON document at an address.
    case http(URL, headers: [String: String], secret: KeychainItem?)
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
        default: "could not be read"
        }
    }
}

/// Every connection there is, and reading them.
public actor Connections {
    /// Longer than any sensible reply; more is refused, not kept.
    static let largestReply = 4 << 20

    private let config: ConfigStore
    private let file: URL
    private let store: any SecretStore
    private let replies: SharedReplies
    private let own: OwnSources?
    /// Read from the Keychain once, and again after a key was refused.
    private var secrets: [String: String] = [:]

    /// `own` is what hubbar works out itself, which only the app has.
    public init(config: ConfigStore = ConfigStore(), secrets: any SecretStore = LoginKeychain(), replies: SharedReplies = SharedReplies(), own: OwnSources? = nil) {
        self.config = config
        file = config.file.deletingLastPathComponent().appending(path: "connections.json")
        store = secrets
        self.replies = replies
        self.own = own
    }

    /// The names a program can ask for, with what each is.
    public func list() throws -> [(name: String, about: String)] {
        try OwnSources.names + all().sorted { $0.key < $1.key }.map { name, connection in
            switch connection {
            case let .http(url, _, _): (name, "JSON from \(url.host() ?? "an address")")
            case let .each(parts): (name, "one reply with \(parts.keys.sorted().joined(separator: ", "))")
            case let .file(file): (name, "JSON from the file \(file.lastPathComponent)")
            case .hubAccounts: (name, "the accounts of your hubs, each with provider, usage and resets as the provider answers")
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
                return try await .reply(own.read(name))
            }
            guard let connection = all[name] else { throw ConnectionProblem("there is no connection called \"\(name)\"\(all.isEmpty ? "" : ". There is: \(all.keys.sorted().joined(separator: " "))")") }
            return .reply(try await read(connection, replies.reading(atMost: age)))
        } catch {
            return .failure(ConnectionProblem(error).words)
        }
    }

    // MARK: What there is

    /// `connections.json`, such as
    /// `{"weather": {"url": "https://…", "headers": {"Authorization": "Bearer {secret}"}}}`.
    /// or `{"notes": {"file": "~/notes.json"}}` for one on this Mac. `{secret}` is the password of the Keychain item `connection:weather` of hubbar's service.
    private struct Written: Decodable {
        let url: URL?
        let file: String?
        let headers: [String: String]?
        let each: [String: Written]?

        func connection(_ name: String) throws -> Connection {
            if let each, url == nil, file == nil { return .each(Dictionary(uniqueKeysWithValues: try each.map { ($0.key, try $0.value.connection("\(name).\($0.key)")) })) }
            if let file, url == nil, each == nil {
                let path = NSString(string: file).expandingTildeInPath
                guard path.hasPrefix("/") else { throw ConnectionProblem("connections.json: the file of \"\(name)\" needs its whole path") }
                return .file(URL(filePath: path))
            }
            guard let url, each == nil, file == nil, ["http", "https"].contains(url.scheme?.lowercased()) else {
                throw ConnectionProblem("connections.json: \"\(name)\" needs one of: a url starting with http, a file, or each")
            }
            let headers = headers ?? [:]
            let needsSecret = headers.values.contains { $0.contains("{secret}") }
            return .http(url, headers: headers, secret: needsSecret ? .ofHubbar("connection:\(name)") : nil)
        }
    }

    private func all() throws -> [String: Connection] {
        var found = try fromSources()
        guard FileManager.default.fileExists(atPath: file.path) else { return found }
        let written: [String: Written]
        do { written = try JSONDecoder().decode([String: Written].self, from: Data(contentsOf: file)) } catch { throw ConnectionProblem("connections.json can't be read") }
        for (name, one) in written { found[name] = try one.connection(name) }
        return found
    }

    /// The sources already set up in the studio, so nobody has to enter them twice.
    private func fromSources() throws -> [String: Connection] {
        let sources: [SourceConfig]
        do { sources = try config.load().sources.filter(\.enabled) } catch { throw ConnectionProblem("hubbar.json can't be read") }
        func reachable(_ kind: SourceConfig.Kind) -> [(url: URL, source: SourceConfig)] { sources.filter { $0.kind == kind }.compactMap { source in source.url.map { ($0, source) } } }
        var found: [String: Connection] = [:]
        let machines = reachable(.machine)
        let names = uniqueNames(machines.map { ($0.source.displayName, $0.source.id) })
        if !machines.isEmpty {
            found["machines"] = .each(Dictionary(uniqueKeysWithValues: zip(names, machines.map { url, source in
                .http(url.appending(path: "v1/snapshot"), headers: ["Authorization": "Bearer {secret}"], secret: SourceSecrets.item("token", of: source.id))
            })))
        }
        let hubs = reachable(.cliProxy).map { (url: $0.url, hub: $0.source) }
        if !hubs.isEmpty { found["accounts"] = .hubAccounts(hubs) }
        return found
    }

    // MARK: Reading

    private func read(_ connection: Connection, _ transport: @escaping Transport) async throws -> JSON {
        switch connection {
        case let .http(url, headers, item):
            let secret = try item.map { try self.secret($0) } ?? nil
            var request = URLRequest(url: url, timeoutInterval: 8)
            for (name, value) in headers {
                // A machine without a token is asked without one.
                if value.contains("{secret}") { if let secret { request.setValue(value.replacing("{secret}", with: secret), forHTTPHeaderField: name) } } else { request.setValue(value, forHTTPHeaderField: name) }
            }
            let (data, response) = try await transport(request)
            if [401, 403].contains(response.statusCode) {
                if let item { secrets[item.account] = nil }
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
                guard let key = try SourceSecrets(store: store).read("management-key", of: hub.id) else { throw ConnectionProblem("has no management key") }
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

    private func secret(_ item: KeychainItem) throws -> String? {
        if let known = secrets[item.account] { return known }
        // A key pasted with its line break would be refused, and no key has spaces around it.
        let secret = try store.read(item)?.trimmingCharacters(in: .whitespacesAndNewlines)
        secrets[item.account] = secret
        return secret
    }

    private static func json(_ data: Data) throws -> JSON {
        guard data.count <= largestReply else { throw ConnectionProblem("answered with more than hubbar takes") }
        return try JSONDecoder().decode(JSON.self, from: data)
    }
}
