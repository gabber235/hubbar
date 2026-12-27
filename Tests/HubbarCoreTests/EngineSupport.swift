import Foundation
@testable import HubbarCore
import Synchronization
import Testing

/// A clock that only moves when a test moves it.
final class HandClock: Sendable {
    private struct State {
        var now: Date
        var sleepers: [UUID: (until: Date, wake: CheckedContinuation<Void, any Error>)] = [:]
    }

    private let state: Mutex<State>

    init(_ start: Date) { state = Mutex(State(now: start)) }

    var now: Date { state.withLock { $0.now } }
    /// How many loops wait for their next turn.
    var waiting: Int { state.withLock { $0.sleepers.count } }

    var clock: AppClock {
        AppClock(now: { self.now }, sleep: { try await self.sleep($0) })
    }

    func advance(_ seconds: TimeInterval) {
        let due = state.withLock { state in
            state.now += seconds
            let due = state.sleepers.filter { $0.value.until <= state.now }
            for id in due.keys { state.sleepers[id] = nil }
            return due.values.map(\.wake)
        }
        due.forEach { $0.resume() }
    }

    private func sleep(_ seconds: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { wake in
                state.withLock { $0.sleepers[id] = ($0.now + seconds, wake) }
                if Task.isCancelled { cancel(id) }
            }
        } onCancel: {
            cancel(id)
        }
    }

    private func cancel(_ id: UUID) {
        state.withLock { $0.sleepers.removeValue(forKey: id)?.wake }?.resume(throwing: CancellationError())
    }
}

/// Servers answered from a test: by host, with every request kept. A held host answers once it is
/// let go.
final class FakeWeb: Sendable {
    typealias Answer = @Sendable (URLRequest) throws -> (Int, Data)

    private struct State {
        var answers: [String: Answer] = [:]
        var requests: [URLRequest] = []
        var held: Set<String> = []
        var answered: [String: Int] = [:]
    }

    private let state = Mutex(State())

    func answer(_ host: String, _ answer: @escaping Answer) { state.withLock { $0.answers[host] = answer } }
    func answer(_ host: String, json: String) { answer(host) { _ in (200, Data(json.utf8)) } }
    func hold(_ host: String) { state.withLock { _ = $0.held.insert(host) } }
    func letGo(_ host: String) { state.withLock { _ = $0.held.remove(host) } }
    func requests(_ host: String) -> [URLRequest] { state.withLock { $0.requests.filter { $0.url?.host() == host } } }
    func answered(_ host: String) -> Int { state.withLock { $0.answered[host] ?? 0 } }

    var transport: Transport {
        { request in
            let host = request.url?.host() ?? ""
            let answer = self.state.withLock { state in
                state.requests.append(request)
                return state.answers[host]
            }
            // Deaf to cancellation, like an answer that is already on its way. A test that fails
            // before it lets go must still end.
            let end = ContinuousClock.now + .seconds(60)
            while self.state.withLock({ $0.held.contains(host) }) {
                guard ContinuousClock.now < end else { throw URLError(.timedOut) }
                await Task.detached { try? await Task.sleep(for: .milliseconds(1)) }.value
            }
            defer { self.state.withLock { $0.answered[host, default: 0] += 1 } }
            guard let answer else { throw URLError(.cannotConnectToHost) }
            let (status, data) = try answer(request)
            // Only Usage Keeper's login looks at the cookie.
            let headers = ["Set-Cookie": "\(UsageKeeperAPI.sessionCookie)=session"]
            return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
    }
}

/// Secrets in memory, which can be made to fail as a Keychain does.
final class MemorySecrets: SecretStore {
    struct Refused: Error {}
    enum Trouble: Equatable {
        case refusesWrites, garblesWrites, refusesReads
        /// Fails to delete the one item, by its account name.
        case refusesDelete(String)
        /// The same, and takes no write from then on.
        case breaksAtDelete(String)
    }

    private let items = Mutex<[String: String]>([:])
    let trouble = Mutex<Trouble?>(nil)

    init(_ items: [String: String] = [:]) { self.items.withLock { $0 = items } }

    /// Every secret, by Keychain account name.
    var all: [String: String] { items.withLock { $0.filter { !$0.key.hasPrefix("address:") } } }
    /// Where each may go, by the same name.
    var addresses: [String: String] { items.withLock { items in Dictionary(uniqueKeysWithValues: items.filter { $0.key.hasPrefix("address:") }.map { (String($0.key.dropFirst(8)), $0.value) }) } }

    func read(_ item: KeychainItem) throws -> String? {
        if trouble.withLock({ $0 }) == .refusesReads { throw Refused() }
        return items.withLock { $0[item.account] }
    }

    func write(_ secret: String, to item: KeychainItem) throws {
        let trouble = trouble.withLock { $0 }
        if trouble == .refusesWrites { throw Refused() }
        items.withLock { $0[item.account] = trouble == .garblesWrites ? "?" : secret }
    }

    func delete(_ item: KeychainItem) throws {
        try trouble.withLock { trouble in
            guard trouble == .refusesDelete(item.account) || trouble == .breaksAtDelete(item.account) else { return }
            if case .breaksAtDelete = trouble { trouble = .refusesWrites }
            throw Refused()
        }
        items.withLock { $0[item.account] = nil }
    }
}

/// The alerts remembered as told, in place of the app's own settings.
final class HeldAlerts: Sendable {
    let ids = Mutex<Set<String>>([])
}

/// An engine with everything outside it made up: a config file of its own, a history in memory,
/// and servers, secrets and a clock the test controls.
@MainActor
final class EngineRig {
    let clock = HandClock(date("2026-12-05T12:00:00Z"))
    let web = FakeWeb()
    let secrets: MemorySecrets
    let history: HistoryStore
    let file = FileManager.default.temporaryDirectory.appending(path: "hubbar-tests-\(UUID().uuidString)/hubbar.json")
    let engine: HubbarEngine
    let held = HeldAlerts()
    var told: [String] = []

    init(
        _ config: Config? = nil, file json: String? = nil, secrets: [String: String] = [:], historyOpens: Bool = true, historyFile: URL? = nil,
        evaluationFolder: URL? = nil,
        runCommand: @escaping AntigravityCLI.CommandRunner = { _, _, _ in throw SourceError.cliNotFound("agy") }
    ) throws {
        self.secrets = MemorySecrets(secrets)
        history = try HistoryStore(file: historyFile)
        if let config { try ConfigStore(file: file).save(config) }
        if let json {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(json.utf8).write(to: file)
        }
        var dependencies = HubbarEngine.Dependencies(
            config: ConfigStore(file: file),
            secrets: SourceSecrets(store: self.secrets),
            openHistory: { [history] in if historyOpens { history } else { throw CocoaError(.fileWriteOutOfSpace) } },
            importLogs: { _ in },
            alertMemory: AlertMemory(load: { [held] in held.ids.withLock { $0 } }, save: { [held] new in held.ids.withLock { $0 = new } }),
            clock: clock.clock,
            transport: web.transport,
            runCommand: runCommand
        )
        if let folder = evaluationFolder {
            dependencies.evaluation = PredictionEvaluation(file: folder.appending(path: "test.sqlite"),
                                                           logs: folder, clock: clock.clock)
        }
        engine = HubbarEngine(dependencies)
        engine.tell = { [weak self] in self?.told.append($0.id) }
    }

    deinit { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    func saved() throws -> Config { try ConfigStore(file: file).load() }

    /// Waits for work under way to bring about `condition`. Gives up after a number of turns on the
    /// main actor, not after a time: the view tests keep that actor busy for as long as they take.
    func until(_ what: Comment, _ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0 ..< 5000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("Never happened: \(what)", sourceLocation: sourceLocation)
        throw CancellationError()
    }

    static func machineJSON(_ name: String, cpu: Double = 18) -> String {
        """
        {"hostname": "\(name)", "os": "linux", "arch": "x86_64", "observed_at": 1796472000.0,
         "uptime_seconds": 60, "cpu_percent": \(cpu), "cpu_cores": 8, "load_1m": 1, "load_5m": 1, "load_15m": 1,
         "memory_used_bytes": 1, "memory_total_bytes": 2, "swap_used_bytes": 0, "swap_total_bytes": 0,
         "top_cpu_processes": [], "top_memory_processes": [], "t3_threads": [],
         "disks": [{"name": "/dev/sda", "mount_point": "/", "total_bytes": 100, "available_bytes": 5}]}
        """
    }
}

extension SourceConfig {
    static func machine(_ id: String, host: String, options: [String: String] = [:]) -> SourceConfig {
        SourceConfig(id: id, kind: .machine, options: options.merging(["url": "http://\(host):9410"]) { $1 })
    }
}
