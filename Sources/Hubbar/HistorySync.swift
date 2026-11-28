import Foundation
import HubbarCore
import Observation

/// Keeps the local usage history current: syncs Usage Keeper every few minutes, imports the local
/// logs once after the first sync, and stores every quota reading the app sees.
@MainActor
@Observable
final class HistorySync {
    /// Why the history is not current, when it is not.
    private(set) var problem: String?

    let store: HistoryStore
    private let client: UsageKeeperClient
    private var loop: Task<Void, Never>?
    private var importing = false

    private static let interval = Duration.seconds(300)

    init(store: HistoryStore, client: UsageKeeperClient) {
        self.store = store
        self.client = client
    }

    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sync()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func stop() {
        loop?.cancel()
    }

    func record(_ windows: [QuotaWindow], account: AccountID, at date: Date) {
        do {
            try store.record(windows.map { QuotaSample(account: account, observedAt: date, window: $0) })
        } catch {
            problem = "Could not store a quota reading: \(error)"
        }
    }

    private func sync() async {
        do {
            try await client.sync(into: store, now: Date())
            problem = nil
        } catch HubError.unauthorized {
            problem = "Usage Keeper refused the password."
            return
        } catch {
            problem = "Usage Keeper: \(error.localizedDescription)"
            return
        }
        importLocalLogs()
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
                if case let .failure(error) = outcome { self.problem = "Importing local logs failed: \(error)" }
            }
        }
    }
}
