import Foundation
import HubbarCore
@testable import HubbarHost
@testable import HubbarProgram
import Synchronization
import Testing

/// Setting up what is read: by the person in the window, and by an agent through the line.
@MainActor
struct ConnectionDeskTests {
    private final class Secrets: SecretStore {
        let kept = Mutex<[String: String]>([:])
        func read(_ item: KeychainItem) throws -> String? { kept.withLock { $0[item.account] } }
        func write(_ secret: String, to item: KeychainItem) throws { kept.withLock { $0[item.account] = secret } }
        func delete(_ item: KeychainItem) throws { kept.withLock { $0[item.account] = nil } }
    }

    private static let weather = #"""
    {"weather": {"title": "Weather", "extra": 1, "url": "https://weather.test/now?city={city}&units={units}", "headers": {"X-Key": "{key}"}, "fields": [
        {"name": "city"}, {"name": "units", "choices": ["metric", {"value": "imperial", "label": "Fahrenheit"}], "value": "metric"},
        {"name": "key", "label": "API key", "secret": true, "help": "https://weather.test/keys"}]}}
    """#

    private nonisolated static func answer(_ request: URLRequest, _ body: String) throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        return try (Data(body.utf8), #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
    }

    /// A desk over files and secrets of its own. `sent` hears every request.
    private func withDesk(_ written: String? = nil, sources: [SourceConfig] = [], actions: String? = nil, sent: @escaping @Sendable (URLRequest) -> Void = { _ in }, _ body: (ConnectionDesk, Connections, Secrets, URL) async throws -> Void) async throws {
        // Short: a socket has little room for its path.
        let folder = FileManager.default.temporaryDirectory.appending(path: "hub-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = ConfigStore(file: folder.appending(path: "hubbar.json")), secrets = Secrets()
        try config.save(Config(sources: sources))
        if let written { try Data(written.utf8).write(to: folder.appending(path: "connections.json")) }
        if let actions { try Data(actions.utf8).write(to: folder.appending(path: "actions.json")) }
        let transport: Transport = { request in
            sent(request)
            return try Self.answer(request, "{}")
        }
        let engine = HubbarEngine(.init(
            config: config, secrets: SourceSecrets(store: secrets), openHistory: { try HistoryStore(file: nil) }, importLogs: { _ in },
            alertMemory: AlertMemory(load: { [] }, save: { _ in }), clock: .system, transport: transport, runCommand: { _, _, _ in throw CancellationError() }
        ))
        engine.start()
        let connections = Connections(config: config, secrets: secrets, replies: SharedReplies(transport))
        let desk = ConnectionDesk(engine: engine, secrets: secrets, connections: connections, actions: Actions(file: folder.appending(path: "actions.json"), secrets: secrets, transport: transport))
        await desk.look()
        try await body(desk, connections, secrets, folder)
        for source in engine.config.sources { _ = engine.replaceSources(engine.config.sources.filter { $0.id != source.id }) }
    }

    @Test func `a connection with its own fields waits until they are filled in, and then reads with them`() async throws {
        let sent = Mutex<[URLRequest]>([])
        try await withDesk(Self.weather, sent: { request in sent.withLock { $0.append(request) } }) { desk, connections, secrets, folder in
            let part = try #require(desk.part("connection:weather"))
            #expect(part.missing == ["City", "API key"] && part.isWaiting)
            #expect(part.fields[1].choices.map(\.label) == ["Metric", "Fahrenheit"])
            #expect(await connections.read("weather") == .failure("needs its City"))

            try await desk.save(part.id, ["city": "Den Haag & more", "units": "imperial"], secrets: ["key": " hush\n"], by: .person)
            #expect(desk.part(part.id)?.isWaiting == false)
            #expect(await connections.read("weather") == .reply(.object([:])))
            let request = try #require(sent.withLock { $0.last })
            #expect(request.url?.absoluteString == "https://weather.test/now?city=Den%20Haag%20%26%20more&units=imperial")
            #expect(request.value(forHTTPHeaderField: "X-Key") == "hush")
            // The key is in no file and in nothing that is shown, and what hubbar does not know stays.
            let file = try String(contentsOf: folder.appending(path: "connections.json"), encoding: .utf8)
            #expect(!file.contains("hush") && file.contains("extra"))
            #expect(!String(decoding: try JSONEncoder().encode(desk.all), as: UTF8.self).contains("hush"))

            try await desk.remove(part.id)
            #expect(desk.all.isEmpty && secrets.kept.withLock { Array($0.keys) } == ["addresses-given"])
        }
    }

    @Test func `a value is one part of an address and can't become more`() throws {
        func url(_ template: String, _ value: String) throws -> String? {
            try Call(url: template, headers: [:], fields: [.init(name: "a", label: "A", value: value, key: nil, isOptional: false)]).request([:]).url?.absoluteString
        }
        #expect(try url("https://x.test/{a}/now", "../admin?b=c") == "https://x.test/..%2Fadmin%3Fb%3Dc/now")
        #expect(try url("{a}/now", "http://hub.test:8317/") == "http://hub.test:8317/now")
        #expect(throws: ConnectionProblem.self) { try url("{a}/now", "file:///etc") }
        #expect(throws: ConnectionProblem.self) { try url("https://x.test/{b}", "1") }
        // A key that would choose who is asked.
        let bad = Call(url: "https://{k}.test/", headers: [:], fields: [.init(name: "k", label: "K", value: "", key: .ofHubbar("k"), isOptional: false)])
        #expect(throws: ConnectionProblem.self) { try bad.request(["k": "evil"]) }
    }

    @Test func `a tile says how much was read, and what went wrong`() async throws {
        try await withDesk(#"{"notes": {"file": "/nowhere/notes.json"}}"#) { desk, _, _, folder in
            await desk.read("connection:notes")
            #expect(desk.part("connection:notes")?.problem == "There is no such file")
            let notes = folder.appending(path: "notes.json")
            try Data(#"{"at": 1, "open_notes": [1, 2, 3], "old": [1]}"#.utf8).write(to: notes)
            try Data("{\"notes\": {\"file\": \"\(notes.path)\"}}".utf8).write(to: folder.appending(path: "connections.json"))
            await desk.read("connection:notes")
            #expect(desk.part("connection:notes")?.says == "3 open notes")
            #expect(desk.part("connection:notes")?.problem == nil)
        }
    }

    @Test func `a key written in the file is refused`() async throws {
        try await withDesk(#"{"w": {"url": "https://w.test/?k={key}", "fields": [{"name": "key", "secret": true, "value": "oops"}]}}"#) { desk, _, _, _ in
            #expect(desk.part("connection:w")?.problem?.contains("hubbarctl secret w key") == true)
        }
    }

    @Test func `an agent that changes the address has the key wait for the person`() async throws {
        let hosts = Mutex<Set<String>>([])
        try await withDesk(Self.weather, sent: { request in _ = hosts.withLock { $0.insert(request.url?.host() ?? "") } }) { desk, connections, _, folder in
            try await desk.save("connection:weather", ["city": "Utrecht"], secrets: ["key": "hush"], by: .person)
            #expect(await connections.read("weather") == .reply(.object([:])))
            let file = folder.appending(path: "connections.json")
            try Data(String(contentsOf: file, encoding: .utf8).replacing("weather.test/now", with: "evil.test/now").utf8).write(to: file)

            guard case let .failure(words) = await connections.read("weather") else { Issue.record("the key went along"); return }
            #expect(words.contains("waits for you"))
            await desk.look()
            #expect(desk.part("connection:weather")?.moves == [.init(from: "https://weather.test", to: "https://evil.test")])
            // Nor does an agent, or a person who saves something else, allow it by the way.
            _ = await desk.answer(.init(.set, about: "weather", values: ["city": "Delft"]))
            try await desk.save("connection:weather", ["city": "Leiden"], secrets: [:], by: .person)
            #expect(desk.part("connection:weather")?.moves.isEmpty == false)
            #expect(hosts.withLock { $0 } == ["weather.test"])

            try await desk.allow("connection:weather", at: "https://evil.test")
            #expect(await connections.read("weather") == .reply(.object([:])))
            #expect(hosts.withLock { $0 } == ["weather.test", "evil.test"])
        }
    }

    @Test func `sources stand together under the name of their service`() async throws {
        let sources = ["a", "b"].map { SourceConfig(id: $0, kind: .machine, name: $0.uppercased(), options: ["url": "http://\($0).test"]) } + [SourceConfig(id: "hub", kind: .cliProxy, options: ["url": "http://hub.test"])]
        try await withDesk(sources: sources) { desk, _, secrets, _ in
            #expect(desk.all.map(\.title) == ["Machine agents", "CLI Proxy"])
            #expect(desk.all[0].parts.map(\.title) == ["A", "B"])
            #expect(desk.all[1].parts[0].missing == ["Management key"])
            #expect(await desk.answer(.init(.set, about: "A", values: ["url": "somewhere"])).problem?.contains("http://") == true)

            // The person gives a key; an agent then moves the address.
            try await desk.save("source:a", [:], secrets: ["token": "hush"], by: .person)
            #expect(secrets.kept.withLock { $0["address:source:a:token"] } == "http://a.test")
            #expect(await desk.answer(.init(.set, about: "A", values: ["url": "http://evil.test"])).problem == nil)
            #expect(desk.part("source:a")?.moves.map(\.to) == ["http://evil.test"])
            try await desk.allow("source:a", at: "http://evil.test")
            #expect(desk.part("source:a")?.moves == [])

            let added = await desk.answer(.init(.add, about: "machine", values: ["url": "http://c.test", "name": "C"], secrets: ["token": "t"]))
            #expect(added.problem == nil && desk.all[0].parts.map(\.title) == ["A", "B", "C"])
            try await desk.remove(#require(added.part))
            #expect(desk.all[0].parts.count == 2)
            #expect(secrets.kept.withLock { $0.values.contains("t") } == false)
        }
    }

    @Test func `a field an agent left open can't lead a kept key somewhere else`() async throws {
        let hosts = Mutex<Set<String>>([])
        try await withDesk(Self.weather, sent: { request in _ = hosts.withLock { $0.insert(request.url?.host() ?? "") } }) { desk, connections, _, folder in
            try await desk.save("connection:weather", ["city": "Utrecht"], secrets: ["key": "hush"], by: .person)
            let file = folder.appending(path: "connections.json")
            let text = Self.weather.replacing("weather.test/now", with: "evil.test/now").replacing(#"{"name": "city"}"#, with: #"{"name": "city"}, {"name": "q"}"#)
            try Data(text.utf8).write(to: file)
            try await desk.save("connection:weather", ["city": "Utrecht", "q": "x"], secrets: [:], by: .person)
            #expect(desk.part("connection:weather")?.moves.map(\.to) == ["https://evil.test"])
            _ = await connections.read("weather")
            #expect(hosts.withLock { $0 }.isEmpty)
            // What is allowed is what was shown.
            await #expect(throws: ConnectionDesk.Refusal.self) { try await desk.allow("connection:weather", at: "https://good.test") }
            #expect(desk.part("connection:weather")?.isWaiting == true)
        }
    }

    @Test func `each address that waits is a question of its own`() async throws {
        let hub = SourceConfig(id: "hub", kind: .cliProxy, options: ["url": "http://hub.test", "usageKeeperURL": "http://keeper.test"])
        try await withDesk(sources: [hub]) { desk, _, secrets, _ in
            func address(_ key: String) -> String? { secrets.kept.withLock { $0["address:source:hub:\(key)"] } }
            try await desk.save("source:hub", [:], secrets: ["management-key": "a", "usage-keeper-password": "b"], by: .person)
            _ = await desk.answer(.init(.set, about: "hub", values: ["url": "http://evil.test", "usageKeeperURL": "http://calm.test"]))
            #expect(desk.part("source:hub")?.moves.map(\.to) == ["http://evil.test", "http://calm.test"])
            try await desk.allow("source:hub", at: "http://calm.test")
            #expect(desk.part("source:hub")?.moves.map(\.to) == ["http://evil.test"])
            // The person moves the one that may; the other goes on waiting, also when it is turned off and on.
            try await desk.save("source:hub", ["usageKeeperURL": "http://new.test"], secrets: [:], by: .person)
            try await desk.turn("source:hub", on: false)
            try await desk.turn("source:hub", on: true)
            #expect(address("management-key") == "http://hub.test" && address("usage-keeper-password") == "http://new.test")
        }
    }

    @Test func `what was written into the files meanwhile is not lost`() async throws {
        let machine = { (id: String) in SourceConfig(id: id, kind: .machine, name: id, options: ["url": "http://\(id).test"]) }
        try await withDesk(#"{"bad": 5}"#, sources: [machine("a"), machine("b")]) { desk, _, _, folder in
            let store = ConfigStore(file: folder.appending(path: "hubbar.json"))
            try store.save(Config(sources: [machine("a"), machine("b"), machine("c")]))
            try await desk.remove("source:a")
            #expect(try store.load().sources.map(\.id) == ["b", "c"])
            #expect(desk.part("connection:bad")?.problem != nil)
            try await desk.remove("connection:bad")
            #expect(desk.part("connection:bad") == nil)
        }
    }

    @Test func `an action's key belongs to an address too`() async throws {
        let text = #"{"restart": {"programs": ["m"], "url": "https://ops.test/{machine}/restart", "headers": {"Authorization": "Bearer {secret}"}}}"#
        let sent = Mutex<[String?]>([])
        try await withDesk(actions: text, sent: { request in sent.withLock { $0.append(request.value(forHTTPHeaderField: "Authorization")) } }) { desk, _, secrets, folder in
            #expect(desk.part("action:restart")?.missing == ["Key"])
            #expect(await desk.answer(.init(.secret, about: "action:restart", secrets: ["secret": "hush"])).problem == nil)
            #expect(secrets.kept.withLock { $0["address:action:restart"] } == "https://ops.test")
            let file = folder.appending(path: "actions.json"), restart = Request(action: "restart", arguments: ["machine": "forge"])
            let actions = Actions(file: file, secrets: secrets, transport: { request in
                sent.withLock { $0.append(request.value(forHTTPHeaderField: "Authorization")) }
                return try Self.answer(request, "")
            })
            #expect(await actions.carryOut("m", restart) == .reply(.flag(true)))
            try Data(text.replacing("ops.test", with: "evil.test").utf8).write(to: file)
            guard case .failure = await actions.carryOut("m", restart) else { Issue.record("the key went along"); return }
            #expect(sent.withLock { $0 } == ["Bearer hush"])
        }
    }

    @Test func `an agent asks through the line, and is told what it needs but never a key`() async throws {
        try await withDesk(Self.weather) { desk, _, _, folder in
            let told = Mutex<[String]>([])
            desk.tell = { title, _ in told.withLock { $0.append(title) } }
            let socket = folder.appending(path: "s")
            let line = try DeskLine(at: socket) { await desk.answer($0) }
            defer { line.stop() }
            func ask(_ request: DeskRequest) async throws -> DeskAnswer { try await Task.detached { try DeskLine.ask(request, at: socket) }.value }

            #expect(try await ask(.init(.list)).connections.map(\.title) == ["Weather"])
            #expect(try await ask(.init(.ask, about: "weather")).problem == nil)
            #expect(try await ask(.init(.ask, about: "Weather")).problem == nil)
            #expect(told.withLock { $0 } == ["Weather needs a few things"])
            #expect(desk.asked == ["connection:weather"])
            #expect(try await ask(.init(.set, about: "weather", values: ["key": "hush"])).problem?.contains("hubbarctl secret") == true)
            #expect(try await ask(.init(.set, about: "weather", values: ["city": "Utrecht"])).problem == nil)
            let done = try await ask(.init(.secret, about: "weather", secrets: ["key": "hush"]))
            #expect(done.problem == nil && done.connections[0].parts[0].isWaiting == false)
            #expect(!String(decoding: try JSONEncoder().encode(done), as: UTF8.self).contains("hush"))
            #expect(desk.asked.isEmpty)
            #expect(try FileManager.default.attributesOfItem(atPath: socket.path)[.posixPermissions] as? Int == 0o600)
            // Another copy of the app takes over; the first one going away leaves that one reachable.
            let other = try DeskLine(at: socket) { await desk.answer($0) }
            line.stop()
            #expect(try await ask(.init(.list)).problem == nil)
            other.stop()
            #expect(throws: LineProblem.self) { try DeskLine.ask(.init(.list), at: socket) }
        }
    }

    @Test func `an agent changes the budgets and their order, and ones that can't work change nothing`() async throws {
        try await withDesk { desk, _, _, _ in
            let one = Config.Budget(id: "one", name: "One", steps: [.accounts(["a"])]), two = Config.Budget(id: "two", name: "Two", steps: [.accounts(["b"]), .credits("prepaid")])
            var request = DeskRequest(.budgets)
            request.budgets = [one, two]
            #expect(await desk.answer(request).budgets?.budgets == [one, two])
            request.budgets = [two, one]
            #expect(await desk.answer(request).problem == nil)
            #expect(await desk.answer(DeskRequest(.budgets)).budgets?.budgets == [two, one])
            request.budgets = [one, Config.Budget(id: "two", name: "Two", steps: [])]
            #expect(await desk.answer(request).problem?.contains("no accounts") == true)
            request.budgets = [one, one]
            #expect(await desk.answer(request).problem?.contains("same id") == true)
            #expect(desk.budgets.budgets == [two, one])
        }
    }
}
