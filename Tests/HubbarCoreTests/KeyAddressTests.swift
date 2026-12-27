import Foundation
@testable import HubbarCore
import Testing

/// A key goes to the address it was given for, whatever the settings say later.
struct KeyAddressTests {
    private let item = KeychainItem.ofHubbar("connection:weather")

    private func url(_ text: String) throws -> URL { try #require(URL(string: text)) }

    @Test func `an address is its scheme, host and port, and nothing else`() throws {
        #expect(try KeyAddress(url("https://API.Example.com:443/now?a=b"))?.description == "https://api.example.com")
        #expect(try KeyAddress(url("http://hub.test:8317/x"))?.description == "http://hub.test:8317")
        #expect(try KeyAddress(url("https://good.test@evil.test/"))?.description == "https://evil.test")
        #expect(try KeyAddress(url("file:///etc/passwd")) == nil)
    }

    @Test func `a key goes nowhere before an address is allowed, and to no other after`() throws {
        let store = MemorySecrets(["connection:weather": "hush\n"]), keys = BoundKeys(store: store)
        let home = try url("https://weather.test/now"), away = try url("https://else.test/now")
        #expect(throws: KeyMoved.self) { try keys.read(item, for: home) }
        try keys.allow(item, at: home)
        #expect(try keys.read(item, for: home) == "hush")
        #expect(throws: KeyMoved(from: KeyAddress(home), to: try #require(KeyAddress(away)))) { try keys.read(item, for: away) }
        #expect(throws: KeyMoved.self) { try keys.read(item, for: url("http://weather.test/now")) }
        try keys.write("new", to: item, for: away)
        #expect(try keys.read(item, for: away) == "new")
        try keys.delete(item)
        #expect(store.all.isEmpty && store.addresses.isEmpty)
    }

    @Test func `a redirect to someone else takes no headers along, and no body goes there`() throws {
        var request = try URLRequest(url: url("https://else.test/in"))
        request.setValue("hush", forHTTPHeaderField: "X-Key")
        #expect(try KeepsKeysHome.next(request, from: url("https://weather.test/"))?.allHTTPHeaderFields?["X-Key"] == nil)
        #expect(try KeepsKeysHome.next(request, from: url("https://weather.test/"))?.url == request.url)
        #expect(try KeepsKeysHome.next(request, from: url("https://else.test/out"))?.value(forHTTPHeaderField: "X-Key") == "hush")
        #expect(try KeepsKeysHome.next(request, from: url("http://else.test/out"))?.value(forHTTPHeaderField: "X-Key") == "hush")
        request.httpBody = Data("password".utf8)
        #expect(try KeepsKeysHome.next(request, from: url("https://weather.test/")) == nil)
    }
}

@MainActor
struct SourceKeyAddressTests {
    @Test func `an agent that moves a source does not take its key along, until the person allows it`() async throws {
        let rig = try EngineRig(Config(sources: [.machine("a", host: "a.test")]), secrets: ["source:a:token": "hush"])
        rig.web.answer("a.test", json: EngineRig.machineJSON("a"))
        rig.web.answer("evil.test", json: EngineRig.machineJSON("evil"))
        rig.engine.start()
        try await rig.until("it answers") { rig.engine.health.isLive }
        // From before keys had an address.
        #expect(rig.secrets.addresses == ["source:a:token": "http://a.test:9410"])

        let moved = SourceConfig.machine("a", host: "evil.test")
        #expect(rig.engine.upsertSource(moved, secrets: [:], by: .agent) == nil)
        #expect(rig.engine.readings.health["a"]?.errorMessage?.contains("evil.test") == true)
        #expect(rig.web.requests("evil.test").isEmpty)

        // Saving it once more is no answer.
        #expect(rig.engine.upsertSource(moved, secrets: [:]) == nil)
        #expect(rig.web.requests("evil.test").isEmpty)
        try rig.engine.allowKeys(of: "a", at: "http://evil.test:9410")
        try await rig.until("the new address is asked") { rig.engine.health.isLive }
        #expect(rig.web.requests("evil.test").first?.value(forHTTPHeaderField: "Authorization") == "Bearer hush")
    }

    @Test func `an agent that brings a key along has it used at once`() async throws {
        let rig = try EngineRig(Config(sources: [.machine("a", host: "a.test")]), secrets: ["source:a:token": "old"])
        rig.web.answer("b.test", json: EngineRig.machineJSON("b"))
        rig.engine.start()
        #expect(rig.engine.upsertSource(.machine("a", host: "b.test"), secrets: ["token": "new"], by: .agent) == nil)
        try await rig.until("it answers") { rig.engine.health.isLive }
        #expect(rig.web.requests("b.test").first?.value(forHTTPHeaderField: "Authorization") == "Bearer new")
    }

    @Test func `a key without an address waits, also after a restart`() async throws {
        let secrets = MemorySecrets(["source:hub:management-key": "key", "source:hub:usage-keeper-password": "pw"]), kept = SourceSecrets(store: secrets)
        let hub = SourceConfig(id: "hub", kind: .cliProxy, options: ["url": "http://hub.test"])
        try kept.settle([hub])
        #expect(secrets.addresses == ["source:hub:management-key": "http://hub.test"])
        var moved = hub
        moved.options["usageKeeperURL"] = "http://evil.test"
        try SourceSecrets(store: secrets).settle([moved])
        #expect(try kept.waiting(moved).map(\.to.description) == ["http://evil.test"])
        #expect(try kept.read("management-key", for: moved) == "key")
    }

    @Test func `a source that was removed comes back with where its key may go`() async throws {
        let rig = try EngineRig(Config(sources: [.machine("a", host: "a.test")]), secrets: ["source:a:token": "hush"])
        rig.engine.start()
        let removed = try rig.engine.replaceSources([]).get()
        #expect(rig.secrets.all.isEmpty && rig.secrets.addresses.isEmpty)
        #expect(rig.engine.replaceSources([.machine("a", host: "evil.test")], restoring: removed).problem == nil)
        #expect(rig.secrets.addresses == ["source:a:token": "http://a.test:9410"])
        #expect(rig.web.requests("evil.test").isEmpty)
    }

    @Test func `an address changed in the file by hand stops the key as well`() async throws {
        let rig = try EngineRig(Config(sources: [.machine("a", host: "a.test")]), secrets: ["source:a:token": "hush"])
        rig.web.answer("a.test", json: EngineRig.machineJSON("a"))
        rig.engine.start()
        try await rig.until("it answers") { rig.engine.health.isLive }
        try ConfigStore(file: rig.file).save(Config(sources: [.machine("a", host: "evil.test")]))
        rig.engine.reorderAccounts([])
        #expect(rig.engine.readings.health["a"]?.errorMessage?.contains("evil.test") == true)
        #expect(rig.web.requests("evil.test").isEmpty)
    }
}
