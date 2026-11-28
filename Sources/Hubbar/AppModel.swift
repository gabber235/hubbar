import Foundation
import HubbarCore
import HubbarUI
import Observation

/// The app's live state: what the hub reports and how fresh it is. Owns the polling loop.
@MainActor
@Observable
final class AppModel {
    typealias Connection = MenuContent.Connection

    private(set) var connection = Connection.notConfigured
    private(set) var activity = Activity()
    private(set) var quotas: [AccountID: [QuotaWindow]] = [:]
    private(set) var hubURL: URL?
    private(set) var usageKeeperURL: URL?
    private(set) var history: HistorySync?
    /// When the last poll finished; relative times in the menu count from it.
    private(set) var lastPoll = Date()

    private var quotaFetchedAt: [AccountID: Date] = [:]
    private var client: HubClient?
    private var loop: Task<Void, Never>?
    private let configStore = ConfigStore()

    /// Accounts are listed every 15 s; quota windows come from the provider through the hub, so they
    /// are read every 5 min, and every minute for the busy account.
    private static let accountsInterval = Duration.seconds(15)
    private static let quotaInterval: TimeInterval = 300
    private static let busyQuotaInterval: TimeInterval = 60

    var content: MenuContent {
        MenuContent(connection: connection, accounts: activity.ordered, busy: activity.busy, quotas: quotas, now: lastPoll, historyProblem: history?.problem)
    }

    func start() {
        do {
            let config = try configStore.load()
            hubURL = config.hub?.url
            usageKeeperURL = config.usageKeeper?.url
            startHistory()
            guard let url = hubURL, let key = try KeychainItem.managementKey.read() else {
                connection = .notConfigured
                return
            }
            connect(HubClient(api: HubAPI(baseURL: url, managementKey: key)))
        } catch {
            connection = .failed(String(describing: error))
        }
    }

    func save(hubURL url: URL, managementKey key: String?, usageKeeperURL keeperURL: URL?, usageKeeperPassword password: String?) throws {
        var config = try configStore.load()
        config.hub = .init(url: url)
        config.usageKeeper = keeperURL.map(Config.Service.init(url:))
        try configStore.save(config)
        if let key, !key.isEmpty { try KeychainItem.managementKey.write(key) }
        if let password, !password.isEmpty { try KeychainItem.usageKeeperPassword.write(password) }
        start()
    }

    /// History needs Usage Keeper; without it the menu still shows live quota.
    private func startHistory() {
        history?.stop()
        history = nil
        guard let url = usageKeeperURL else { return }
        do {
            guard let password = try KeychainItem.usageKeeperPassword.read() else { return }
            let store = try HistoryStore(file: HistoryStore.defaultFile())
            let sync = HistorySync(store: store, client: UsageKeeperClient(api: UsageKeeperAPI(baseURL: url), password: password))
            history = sync
            sync.start()
        } catch {
            connection = .failed("Could not open the usage history: \(error)")
        }
    }

    private func connect(_ client: HubClient) {
        loop?.cancel()
        self.client = client
        activity = Activity()
        quotas = [:]
        quotaFetchedAt = [:]
        connection = .connecting
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(for: Self.accountsInterval)
            }
        }
    }

    private func poll() async {
        guard let client else { return }
        do {
            activity.observe(try await client.snapshot())
            connection = .live
            lastPoll = Date()
        } catch {
            connection = .failed(Self.describe(error))
            return
        }
        let now = Date()
        for account in activity.ordered {
            let interval = account.id == activity.busy ? Self.busyQuotaInterval : Self.quotaInterval
            if let fetched = quotaFetchedAt[account.id], now.timeIntervalSince(fetched) < interval { continue }
            quotaFetchedAt[account.id] = now
            // One provider failing must not hide the others; its last known windows stay shown.
            if let windows = try? await client.quota(for: account) {
                quotas[account.id] = windows
                history?.record(windows, account: account.id, at: now)
            }
        }
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case HubError.unauthorized: "The hub refused the management key."
        case let HubError.http(status): "The hub answered HTTP \(status)."
        case let error as URLError: error.localizedDescription
        default: String(describing: error)
        }
    }
}
