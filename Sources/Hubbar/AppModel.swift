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
    private(set) var plans: [AccountID: String] = [:]
    private(set) var hubURL: URL?
    private(set) var usageKeeperURL: URL?
    private(set) var history: HistorySync?
    private(set) var outlooks: [String: PoolOutlook] = [:]
    private(set) var stats: [String: PoolStats] = [:]
    /// What the menu bar and menu show. The layout editor binds to it directly; every change
    /// that differs from the file is written back to it.
    var layout = Layout.standard {
        didSet { saveLayoutIfChanged() }
    }
    /// The layout as the file holds it, so loading it does not write it back.
    private var savedLayout = Layout.standard
    private(set) var layoutProblem: String?
    private(set) var poolProblem: String?
    private var poolConfig: [Config.Pool] = []
    private var accountSettings: [String: Config.AccountSettings] = [:]
    private var outlookAt: Date?
    private var computingOutlook = false
    /// When the last poll finished; relative times in the menu count from it.
    private(set) var lastPoll = Date()
    /// Whether the settings window shows the connection sheet; the menu sets it when a problem
    /// is clicked.
    var showingConnection = false

    private var quotaFetchedAt: [AccountID: Date] = [:]
    private var client: HubClient?
    private var loop: Task<Void, Never>?
    private let configStore = ConfigStore()
    /// Fixed sample data shown instead of the hub's, for recording the real window (`--look`).
    /// Nothing is read from or written to the config, the Keychain or the history then.
    private let sample: MenuContent?

    init(sample: MenuContent? = nil) {
        self.sample = sample
        if let sample {
            layout = sample.layout
            savedLayout = sample.layout
        }
    }

    /// Accounts are listed every 15 s; quota windows come from the provider through the hub, so they
    /// are read every 5 min, and every minute for the busy account.
    private static let accountsInterval = Duration.seconds(15)
    private static let quotaInterval: TimeInterval = 300
    private static let busyQuotaInterval: TimeInterval = 60
    /// The forecast moves slowly; replaying the history every few minutes is plenty.
    private static let outlookInterval: TimeInterval = 300

    var pools: [Pool] { sample?.pools ?? Pool.resolve(poolConfig, accounts: activity.ordered) }

    var content: MenuContent {
        if var sample {
            sample.layout = layout
            return sample
        }
        return MenuContent(connection: connection, accounts: activity.ordered, busy: activity.busy, quotas: quotas, plans: plans, now: lastPoll, historyProblem: history?.problem, pools: pools, outlooks: outlooks, stats: stats, layout: layout)
    }

    func start() {
        guard sample == nil else { return }
        do {
            let config = try configStore.load()
            hubURL = config.hub?.url
            usageKeeperURL = config.usageKeeper?.url
            savedLayout = try LayoutStore().load()
            layout = savedLayout
            poolConfig = config.pools ?? []
            accountSettings = config.accounts ?? [:]
            outlooks = [:]
            stats = [:]
            outlookAt = nil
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

    private func saveLayoutIfChanged() {
        guard sample == nil, layout != savedLayout else { return }
        do {
            try LayoutStore().save(layout)
            savedLayout = layout
            layoutProblem = nil
        } catch {
            layoutProblem = "Could not save the layout: \(error.localizedDescription)"
        }
    }

    /// Gives a pool a new name and short name. A pool hubbar made for a lone account is written
    /// to the config as a pool of that one account, so it keeps its name.
    func rename(_ pool: Pool, name: String, short: String) {
        guard sample == nil else { return }
        do {
            var config = try configStore.load()
            var pools = config.pools ?? []
            if let index = pools.firstIndex(where: { $0.id == pool.id }) {
                pools[index].name = name
                pools[index].short = short.isEmpty ? nil : short
            } else {
                pools.append(Config.Pool(id: pool.id, name: name, short: short.isEmpty ? nil : short, accounts: pool.accounts.map(\.rawValue)))
            }
            config.pools = pools
            try configStore.save(config)
            poolConfig = pools
            poolProblem = nil
        } catch {
            poolProblem = "Could not save the pool's name: \(error.localizedDescription)"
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
        plans = [:]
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
            // The plan rarely changes: read once, apart from the windows, so a refused usage query
            // does not hide it.
            if plans[account.id] == nil, let plan = try? await client.plan(for: account) {
                plans[account.id] = plan
            }
            if let usage = try? await client.usage(for: account) {
                quotas[account.id] = usage.windows
                if let plan = usage.plan { plans[account.id] = plan }
                history?.record(usage.windows, account: account.id, at: now)
            } else if quotas[account.id] == nil, let stored = try? history?.store.lastKnownWindows(account: account.id, now: now), !stored.isEmpty {
                // The provider refuses the query for now (often a rate limit); until it answers,
                // the latest stored reading of each window still holds.
                quotas[account.id] = stored
            }
        }
        refreshOutlook(now: now)
    }

    /// Replays the history and counts its use off the main actor; the menu keeps the last outlook
    /// and stats meanwhile.
    private func refreshOutlook(now: Date) {
        guard let store = history?.store, !computingOutlook else { return }
        if let outlookAt, now.timeIntervalSince(outlookAt) < Self.outlookInterval { return }
        computingOutlook = true
        let outlook = Outlook(pools: pools, accounts: activity.ordered, quotas: quotas, settings: accountSettings, calendar: .current)
        Task.detached(priority: .utility) {
            let result = Result { (try outlook.compute(store: store, now: now), try outlook.stats(store: store, now: now)) }
            await MainActor.run {
                self.computingOutlook = false
                if case let .success((outlooks, stats)) = result {
                    self.outlooks = outlooks
                    self.stats = stats
                    self.outlookAt = now
                }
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
