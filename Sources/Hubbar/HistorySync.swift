import Foundation
import HubbarCore
import HubbarUI
import Observation

/// Keeps the local usage history current: syncs Usage Keeper every few minutes (sooner after a
/// failure, see `SyncStatus`), imports the local logs once after the first sync, and stores every
/// quota reading the app sees.
@MainActor
@Observable
final class HistorySync {
    /// Where the Usage Keeper sync stands, for the menu and the connection settings.
    private(set) var status = SyncStatus()
    /// A failure to store or import history, apart from the sync itself.
    private(set) var storeProblem: String?

    /// Why the history is not current, when it is worth telling.
    var problem: String? { status.problem ?? storeProblem }

    let store: HistoryStore
    private let client: UsageKeeperClient
    private var loop: Task<Void, Never>?
    private var importing = false

    init(store: HistoryStore, client: UsageKeeperClient) {
        self.store = store
        self.client = client
    }

    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.sync() else { return }
                try? await Task.sleep(for: .seconds(delay))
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

    func record(_ windows: [QuotaWindow], account: AccountID, at date: Date) {
        do {
            try store.record(windows.map { QuotaSample(account: account, observedAt: date, window: $0) })
        } catch {
            storeProblem = "Could not store a quota reading: \(error)"
        }
    }

    /// Returns how long to wait before the next sync.
    private func sync() async -> TimeInterval {
        status.began()
        do {
            try await client.sync(into: store, now: Date())
        } catch {
            if Task.isCancelled {
                status.cancelled()
                return SyncStatus.interval
            }
            return status.failed(Self.failure(error), at: Date())
        }
        storeProblem = nil
        importLocalLogs()
        return status.succeeded(at: Date())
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
        let store = store
        Task.detached(priority: .utility) {
            let outcome = Result { try LocalLogImport().runIfNeeded(into: store) }
            await MainActor.run {
                self.importing = false
                if case let .failure(error) = outcome { self.storeProblem = "Importing local logs failed: \(error)" }
            }
        }
    }
}
