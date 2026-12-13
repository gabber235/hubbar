import Foundation
@testable import HubbarCore
import Testing

/// Errors told in plain words, and the editor's one-off try of a source.
@Suite(.serialized)
struct SourceProblemTests {
    let hub = SourceConfig(id: "hub", kind: .cliProxy, options: ["url": "http://hub.test:8317"])
    let node = SourceConfig(id: "build", kind: .machine, name: "build-01", options: ["url": "http://node.test:9410"])

    @Test func errorsAreToldInPlainWords() {
        let said = { (error: any Error) in SourceProblem.describe(error, source: hub) }
        #expect(said(HubError.unauthorized) == "The hub refused the management key. Paste it again in the editor.")
        #expect(SourceProblem.describe(HubError.unauthorized, source: node) == "Hubbar-node refused the token. Paste it again in the editor.")
        #expect(said(HubError.provider(status: 400, message: "Quota gone")) == "Quota gone")
        #expect(said(HubError.upstream(status: 502)).contains("error 502"))
        #expect(said(HubError.http(status: 401)) == "hub.test refused the key. Paste it again in the editor.")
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
        #expect(SourceProblem.serverWords(.cloudCredits) == "the provider")
        #expect(SourceProblem.serverWords(.antigravity) == "the Antigravity CLI")
        #expect(SourceProblem.serverWords(SourceConfig.Kind(rawValue: "other")) == "the source")
        #expect(SourceProblem.describe(HubError.unauthorized, source: SourceConfig(id: "c", kind: .cloudCredits)) == "The provider refused the API key. Paste it again in the editor.")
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
        let session = CheckStubURLProtocol.session { request in
            let url = request.url!
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            switch url.host() {
            case "hub.test": return try (fixture("auth-files"), ok)
            case "node.test": return (Data(Self.machineJSON.utf8), ok)
            case "credits.test": return (Data(#"{"remaining":25.0,"spent_today":2.0,"daily":[]}"#.utf8), ok)
            case "denied.test": return (Data(), HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!)
            default: throw URLError(.cannotConnectToHost)
            }
        }

        let hubOK = await SourceCheck.run(hub, secret: "key", session: session)
        #expect(hubOK.ok)
        #expect(hubOK.words.hasPrefix("Connected. ") && hubOK.words.contains(" account"))
        #expect(await SourceCheck.run(hub, secret: "", session: session) == SourceCheck(ok: false, words: "No management key yet. Paste it in the editor."))
        #expect(await SourceCheck.run(SourceConfig(id: "hub", kind: .cliProxy), secret: "key", session: session).words.contains("address is missing"))
        let denied = SourceConfig(id: "hub", kind: .cliProxy, options: ["url": "http://denied.test"])
        #expect(await SourceCheck.run(denied, secret: "key", session: session) == SourceCheck(ok: false, words: "The hub refused the management key. Paste it again in the editor."))

        #expect(await SourceCheck.run(node, secret: nil, session: session) == SourceCheck(ok: true, words: "Connected to build-01: 8 cores, 1 disk."))
        let down = SourceConfig(id: "m", kind: .machine, options: ["url": "http://down.test:9410"])
        #expect(await SourceCheck.run(down, secret: nil, session: session) == SourceCheck(ok: false, words: "Nothing answers at down.test. Check that hubbar-node is running and the port is right."))
        #expect(await SourceCheck.run(SourceConfig(id: "m", kind: .machine), secret: nil, session: session).ok == false)

        let credits = SourceConfig(id: "oc", kind: .cloudCredits, options: ["provider": "opencode", "url": "https://credits.test/balance"])
        #expect(await SourceCheck.run(credits, secret: "k", session: session) == SourceCheck(ok: true, words: "Connected. $25.00 left."))

        let agy = SourceConfig(id: "agy", kind: .antigravity, options: ["cliPath": "/fake/agy"])
        let usage = try fixture("antigravity-usage")
        let found = await SourceCheck.run(agy, secret: nil) { _, _, _ in CommandOutput(exitCode: 0, stdout: usage) }
        #expect(found == SourceCheck(ok: true, words: "Found the CLI. 2 accounts."))
        let failed = await SourceCheck.run(agy, secret: nil) { _, _, _ in CommandOutput(exitCode: 2, stdout: Data(), stderr: Data("not logged in".utf8)) }
        #expect(failed == SourceCheck(ok: false, words: "The command stopped with error 2: not logged in"))

        #expect(await SourceCheck.run(SourceConfig(id: "x", kind: SourceConfig.Kind(rawValue: "other")), secret: nil).words == "hubbar can't test this kind of source.")
    }

    static let machineJSON = """
    {
      "hostname": "build-01", "os": "linux", "arch": "x86_64", "observed_at": 1764900000.0,
      "uptime_seconds": 60, "cpu_percent": 18.0, "cpu_cores": 8, "load_1m": 1, "load_5m": 1, "load_15m": 1,
      "memory_used_bytes": 1, "memory_total_bytes": 2, "swap_used_bytes": 0, "swap_total_bytes": 0,
      "top_cpu_processes": [], "top_memory_processes": [], "t3_threads": [],
      "disks": [{"name": "/dev/nvme0n1p2", "mount_point": "/", "total_bytes": 1000, "available_bytes": 390}]
    }
    """
}

private final class CheckStubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) throws -> (Data, HTTPURLResponse))?

    static func session(_ newHandler: @escaping @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)) -> URLSession {
        lock.lock()
        handler = newHandler
        lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CheckStubURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let current = Self.handler
        Self.lock.unlock()
        do {
            guard let current else { throw URLError(.badURL) }
            let (data, response) = try current(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
