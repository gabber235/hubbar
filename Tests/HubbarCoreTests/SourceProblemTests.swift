import Foundation
@testable import HubbarCore
import Testing

/// Errors told in plain words, and the editor's one-off try of a source.
@MainActor
struct SourceProblemTests {
    let hub = SourceConfig(id: "hub", kind: .cliProxy, options: ["url": "http://hub.test:8317"])
    let node = SourceConfig(id: "build", kind: .machine, name: "build-01", options: ["url": "http://node.test:9410"])

    @Test func errorsAreToldInPlainWords() {
        let said = { (error: any Error) in SourceProblem.describe(error, source: hub) }
        #expect(said(HubError.unauthorized) == "The hub refused the management key. Paste it again under Connections.")
        #expect(SourceProblem.describe(HubError.unauthorized, source: node) == "Hubbar-node refused the token. Paste it again under Connections.")
        #expect(said(HubError.provider(status: 400, message: "Quota gone")) == "Quota gone")
        #expect(said(HubError.upstream(status: 502)).contains("error 502"))
        #expect(said(HubError.http(status: 401)) == "hub.test refused the key. Paste it again under Connections.")
        #expect(said(HubError.http(status: 404)) == "hub.test answered, but not as the hub. Check the address and port.")
        #expect(said(HubError.http(status: 429)).contains("slow down"))
        #expect(said(HubError.http(status: 503)).contains("error 503"))
        #expect(said(HubError.http(status: 418)) == "hub.test answered with error 418.")
        #expect(said(HubError.malformed("x")).contains("something hubbar can't read"))
        #expect(said(URLError(.cannotFindHost)) == "Can't find hub.test. Check the address.")
        #expect(said(URLError(.cannotConnectToHost)) == "Nothing answers at hub.test. Check that the hub is running and the port is right.")
        #expect(said(URLError(.timedOut)).contains("took too long"))
        #expect(said(URLError(.notConnectedToInternet)).contains("offline"))
        #expect(said(URLError(.secureConnectionFailed)).contains("http or https"))
        #expect(said(URLError(.badURL)).contains("not one hubbar can use"))
        #expect(said(URLError(.cancelled)).hasPrefix("Can't reach hub.test"))
        #expect(said(SourceError.cliNotFound("agy")).hasPrefix("Can't find the agy command"))
        #expect(said(SourceError.cliFailed(exitCode: 2, stderr: " not logged in\n")) == "The command stopped with error 2: not logged in")
        #expect(said(SourceError.cliFailed(exitCode: 2, stderr: "")) == "The command stopped with error 2.")
        #expect(said(SourceError.malformed("x")).contains("newer version"))
        #expect(said(SourceError.timeout("agy")) == "agy took too long to answer. hubbar tries again soon.")
        #expect(said(CocoaError(.fileNoSuchFile)).isEmpty == false)

        // A source without an address is named by its name.
        let cli = SourceConfig(id: "agy", kind: .antigravity, name: "Antigravity")
        #expect(SourceProblem.describe(URLError(.timedOut), source: cli).hasPrefix("Antigravity took too long"))
        #expect(SourceProblem.describe(HubError.malformed("x"), source: cli).hasSuffix("points at the Antigravity CLI."))
        #expect(SourceProblem.describe(HubError.malformed("x"), source: SourceConfig(id: "x", kind: .init(rawValue: "other"))).hasSuffix("points at the source."))
        #expect(SourceProblem.describe(HubError.unauthorized, source: SourceConfig(id: "c", kind: .cloudCredits)) == "The provider refused the API key. Paste it again under Connections.")
    }

    @Test func agesAreShort() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ageWords(since: now.addingTimeInterval(-20), now: now) == "just now")
        #expect(ageWords(since: now.addingTimeInterval(20), now: now) == "just now")
        #expect(ageWords(since: now.addingTimeInterval(-5 * 60), now: now) == "5 min ago")
        #expect(ageWords(since: now.addingTimeInterval(-3 * 3600), now: now) == "3 h ago")
        #expect(ageWords(since: now.addingTimeInterval(-3 * 86400), now: now) == "3 days ago")
    }

    @Test func aTestTriesEachKindOnce() async throws {
        let web = FakeWeb()
        let accounts = try fixture("auth-files")
        web.answer("hub.test") { _ in (200, accounts) }
        web.answer("node.test", json: EngineRig.machineJSON("build-01"))
        web.answer("credits.test", json: #"{"remaining":25.0,"spent_today":2.0,"daily":[]}"#)
        web.answer("denied.test") { _ in (401, Data()) }
        func check(_ source: SourceConfig, _ secrets: [String: String] = [:], run: @escaping AntigravityCLI.CommandRunner = { _, _, _ in throw SourceError.cliNotFound("agy") }) async -> SourceCheck {
            await SourceCheck.run(source, secrets: secrets, access: SourceAccess(transport: web.transport, runCommand: run))
        }

        let hubOK = await check(hub, ["management-key": "key"])
        #expect(hubOK.ok)
        #expect(hubOK.words.hasPrefix("Connected. ") && hubOK.words.contains(" account"))
        #expect(await check(hub, ["management-key": ""]) == SourceCheck(ok: false, words: "No management key yet. Paste it under Connections."))
        #expect(await check(SourceConfig(id: "hub", kind: .cliProxy), ["management-key": "key"]).words.contains("address is missing"))
        let denied = SourceConfig(id: "hub", kind: .cliProxy, options: ["url": "http://denied.test"])
        #expect(await check(denied, ["management-key": "key"]) == SourceCheck(ok: false, words: "The hub refused the management key. Paste it again under Connections."))

        #expect(await check(node) == SourceCheck(ok: true, words: "Connected to build-01: 8 cores, 1 disk."))
        let down = SourceConfig(id: "m", kind: .machine, options: ["url": "http://down.test:9410"])
        #expect(await check(down) == SourceCheck(ok: false, words: "Nothing answers at down.test. Check that hubbar-node is running and the port is right."))
        #expect(await check(SourceConfig(id: "m", kind: .machine)).ok == false)

        let credits = SourceConfig(id: "oc", kind: .cloudCredits, options: ["provider": "opencode", "url": "https://credits.test/balance"])
        #expect(await check(credits, ["token": "k"]) == SourceCheck(ok: true, words: "Connected. $25.00 left."))

        let agy = SourceConfig(id: "agy", kind: .antigravity, options: ["cliPath": "/fake/agy"])
        let usage = try fixture("antigravity-usage")
        let found = await check(agy, run: { _, _, _ in CommandOutput(exitCode: 0, stdout: usage) })
        #expect(found == SourceCheck(ok: true, words: "Found the CLI. 2 accounts."))
        let failed = await check(agy, run: { _, _, _ in CommandOutput(exitCode: 2, stdout: Data(), stderr: Data("not logged in".utf8)) })
        #expect(failed == SourceCheck(ok: false, words: "The command stopped with error 2: not logged in"))

        #expect(await check(SourceConfig(id: "x", kind: SourceConfig.Kind(rawValue: "other"))).words == "hubbar can't test this kind of source.")
    }
}
