import Foundation
import Observation

/// Keeps the local usage history current with one Usage Keeper: syncs every few minutes (sooner
/// after a failure, see `SyncStatus`), and imports the local logs once after the first sync.
@MainActor
@Observable
final class HistorySync {
    /// Where the Usage Keeper sync stands, for the menu and the connection settings.
    private(set) var status = SyncStatus()
    /// A failure to store or import history, apart from the sync itself.
    private(set) var storeProblem: String?

    /// Why the history is not current, when it is worth telling.
    var problem: String? { status.problem ?? storeProblem }

    private let store: HistoryStore
    private let client: UsageKeeperClient
    private let clock: AppClock
    private let importLogs: @Sendable (HistoryStore) throws -> Void
    private var loop: Task<Void, Never>?
    private var importing = false
    @ObservationIgnored var observed: (([UsageEvent]?) -> Void)?

    init(store: HistoryStore, client: UsageKeeperClient, clock: AppClock, importLogs: @escaping @Sendable (HistoryStore) throws -> Void) {
        self.store = store
        self.client = client
        self.clock = clock
        self.importLogs = importLogs
    }

    func start() {
        loop?.cancel()
        loop = Task { [weak self, clock] in
            while !Task.isCancelled {
                guard let delay = await self?.sync() else { return }
                do { try await clock.sleep(delay) } catch { return }
            }
        }
    }

    func stop() {
        loop?.cancel()
    }

    /// Syncs at once instead of waiting for the next attempt. Does nothing while a sync runs.
    func syncNow() {
        guard !status.syncing else { return }
        start()
    }

    /// Returns how long to wait before the next sync.
    private func sync() async -> TimeInterval {
        status.began()
        do {
            let batch = try await client.syncBatch(into: store, now: clock.now())
            if !Task.isCancelled { observed?(batch.events) }
        } catch {
            if Task.isCancelled {
                status.cancelled()
                return SyncStatus.interval
            }
            observed?(nil)
            return status.failed(Self.failure(error), at: clock.now())
        }
        storeProblem = nil
        importLocalLogs()
        return status.succeeded(at: clock.now())
    }

    private static func failure(_ error: any Error) -> SyncStatus.Failure {
        switch error {
        case HubError.unauthorized: .refused
        case let HubError.http(status): .other("The server answered HTTP \(status).")
        case let HubError.malformed(detail): .other("Unexpected answer: \(detail)")
        default: .other(error.localizedDescription)
        }
    }

    /// Reading months of logs takes a while, so it runs off the main actor.
    private func importLocalLogs() {
        guard !importing else { return }
        importing = true
        Task {
            let outcome = await Task.detached(priority: .utility) { [store, importLogs] in Result { try importLogs(store) } }.value
            importing = false
            if case let .failure(error) = outcome { storeProblem = "Importing local logs failed: \(error)" }
        }
    }
}
