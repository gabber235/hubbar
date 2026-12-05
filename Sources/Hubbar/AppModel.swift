import Foundation
import HubbarCore
import HubbarUI
import Observation

/// The app's live state: every configured source, its health, accounts, quotas, history, and
/// forecasts. Owns the per-source polling loops and local SQLite self-bookkeeping.
@MainActor
@Observable
final class AppModel {
    typealias Connection = MenuContent.Connection

    private(set) var connection = Connection.notConfigured
    private(set) var sourceHealth: [String: SourceHealth] = [:]
    private(set) var sources: [SourceConfig] = []
    private(set) var aggregator = SourceAggregator()
    private(set) var machinesBySource: [String: MachineState] = [:]
    private(set) var creditsBySource: [String: CreditSnapshot] = [:]
    private(set) var hubURL: URL?
    private(set) var usageKeeperURL: URL?
    private(set) var antigravityEnabled = false
    private(set) var antigravityCLIPath: String?
    private(set) var history: HistorySync?
    private(set) var historyStoreProblem: String?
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

    private var historyStore: HistoryStore?
    private var hubActivity: [String: Activity] = [:]
    private var quotaFetchedAt: [AccountID: Date] = [:]
    private var sourceLoops: [String: Task<Void, Never>] = [:]
    private let configStore = ConfigStore()
    /// Fixed sample data shown instead of live sources, for recording the real window (`--look`).
    /// Nothing is read from or written to the config, the Keychain or the history then.
    private let sample: MenuContent?

    init(sample: MenuContent? = nil) {
        self.sample = sample
        if let sample {
            layout = sample.layout
            savedLayout = sample.layout
        }
    }

    /// Hub accounts are listed every 15 s; provider quotas are read every 5 min (every minute for
    /// the busy account). Antigravity CLI polls every 2 min by default for fine-grained self-bookkeeping.
    private static let accountsInterval = Duration.seconds(15)
    private static let quotaInterval: TimeInterval = 300
    private static let busyQuotaInterval: TimeInterval = 60
    private static let antigravityInterval: TimeInterval = 120
    /// The forecast moves slowly; replaying the history every few minutes is plenty.
    private static let outlookInterval: TimeInterval = 300

    var accounts: [Account] { aggregator.orderedAccounts }
    var pools: [Pool] { sample?.pools ?? Pool.resolve(poolConfig, accounts: accounts) }
    var machines: [MachineState] { machinesBySource.keys.sorted().compactMap { machinesBySource[$0] } }
    var credits: [CreditSnapshot] { creditsBySource.keys.sorted().compactMap { creditsBySource[$0] } }

    var content: MenuContent {
        if var sample {
            sample.layout = layout
            return sample
        }
        return MenuContent(
            connection: connection,
            accounts: accounts,
            busy: aggregator.busy,
            quotas: aggregator.quotas,
            plans: aggregator.plans,
            now: lastPoll,
            historyProblem: combinedProblem,
            pools: pools,
            outlooks: outlooks,
            stats: stats,
            layout: layout,
            sources: sources,
            sourceHealth: sourceHealth,
            machines: machines,
            credits: credits
        )
    }

    private var combinedProblem: String? {
        if let problem = history?.problem { return problem }
        if let problem = historyStoreProblem { return problem }
        // If at least one source is live, surface a failing sibling source quietly in the banner.
        if connection == .live {
            for source in sources where source.enabled {
                if case let .failed(message) = sourceHealth[source.id] {
                    return "\(source.displayName): \(message)"
                }
            }
        }
        return nil
    }

    func start() {
        guard sample == nil else { return }
        stopAllLoops()
        do {
            let config = try configStore.load()
            hubURL = config.hub?.url
            usageKeeperURL = config.usageKeeper?.url
            savedLayout = try LayoutStore().load()
            layout = savedLayout
            poolConfig = config.pools ?? []
            accountSettings = config.accounts ?? [:]
            sources = config.resolvedSources

            if let agySource = sources.first(where: { $0.kind == .antigravity }) {
                antigravityEnabled = agySource.enabled
                antigravityCLIPath = agySource.cliPath
            } else {
                antigravityEnabled = false
                antigravityCLIPath = nil
            }

            aggregator = SourceAggregator()
            machinesBySource = [:]
            creditsBySource = [:]
            sourceHealth = [:]
            hubActivity = [:]
            quotaFetchedAt = [:]
            outlooks = [:]
            stats = [:]
            outlookAt = nil

            openHistoryStore()
            startUsageKeeperSync()
            startConfiguredSources()
        } catch {
            connection = .failed(String(describing: error))
        }
    }

    private func stopAllLoops() {
        for task in sourceLoops.values { task.cancel() }
        sourceLoops = [:]
    }

    /// Opens the local SQLite history database unconditionally so self-bookkeeping records quota
    /// readings for every provider even when Usage Keeper is not configured.
    private func openHistoryStore() {
        if historyStore != nil { return }
        do {
            historyStore = try HistoryStore(file: HistoryStore.defaultFile())
            historyStoreProblem = nil
        } catch {
            historyStoreProblem = "Could not open the local history store: \(error)"
        }
    }

    private func startConfiguredSources() {
        let enabled = sources.filter(\.enabled)
        guard !enabled.isEmpty else {
            connection = .notConfigured
            return
        }

        var startedAny = false
        for source in enabled {
            switch source.kind {
            case .cliProxy:
                guard let url = source.url else { continue }
                let key = (try? KeychainItem.secret(for: source.id, key: "management-key").read())
                    ?? (source.id == "hub" ? (try? KeychainItem.managementKey.read()) : nil)
                guard let key, !key.isEmpty else { continue }
                startedAny = true
                startCLIProxyLoop(source: source, client: HubClient(api: HubAPI(baseURL: url, managementKey: key)))

            case .antigravity:
                startedAny = true
                startAntigravityLoop(source: source)

            case .machine:
                guard let url = source.url else { continue }
                let token = try? KeychainItem.secret(for: source.id, key: "token").read()
                startedAny = true
                startMachineLoop(source: source, client: MachineClient(baseURL: url, token: token))

            case .cloudCredits:
                let token = try? KeychainItem.secret(for: source.id, key: "token").read()
                startedAny = true
                startCreditLoop(source: source, client: CreditClient(source: source, apiKey: token))

            default:
                continue
            }
        }

        if !startedAny {
            connection = .notConfigured
        } else {
            recomputeConnection()
        }
    }

    private func startCLIProxyLoop(source: SourceConfig, client: HubClient) {
        let sourceID = source.id
        sourceHealth[sourceID] = .connecting
        aggregator.setHealth(.connecting, for: sourceID)
        hubActivity[sourceID] = Activity()
        sourceLoops[sourceID] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollCLIProxy(sourceID: sourceID, client: client)
                try? await Task.sleep(for: Self.accountsInterval)
            }
        }
    }

    private func pollCLIProxy(sourceID: String, client: HubClient) async {
        var activity = hubActivity[sourceID] ?? Activity()
        let previousBusy = activity.busy
        do {
            let snapshot = try await client.snapshot()
            activity.observe(snapshot)
            hubActivity[sourceID] = activity
        } catch {
            let message = Self.describe(error)
            sourceHealth[sourceID] = .failed(message)
            aggregator.setHealth(.failed(message), for: sourceID)
            recomputeConnection()
            return
        }

        let now = Date()
        var quotas = aggregator.snapshots[sourceID]?.quotas ?? [:]
        var plans = aggregator.snapshots[sourceID]?.plans ?? [:]

        for account in activity.ordered {
            let interval = account.id == activity.busy ? Self.busyQuotaInterval : Self.quotaInterval
            if let fetched = quotaFetchedAt[account.id], now.timeIntervalSince(fetched) < interval { continue }
            quotaFetchedAt[account.id] = now

            if plans[account.id] == nil, let plan = try? await client.plan(for: account) {
                plans[account.id] = plan
            }
            if let usage = try? await client.usage(for: account) {
                quotas[account.id] = usage.windows
                if let plan = usage.plan { plans[account.id] = plan }
                recordQuotaSamples(usage.windows, account: account.id, at: now)
            } else if quotas[account.id] == nil, let stored = try? historyStore?.lastKnownWindows(account: account.id, now: now), !stored.isEmpty {
                quotas[account.id] = stored
            }
        }

        let taggedAccounts = activity.ordered.map { account in
            Account(
                id: account.id,
                provider: account.provider,
                label: account.label,
                status: account.status,
                requestsServed: account.requestsServed,
                recentRequests: account.recentRequests,
                sourceID: sourceID
            )
        }
        var active: Set<AccountID> = []
        if let busy = activity.busy, busy != previousBusy || previousBusy == nil {
            active.insert(busy)
        }
        let sourceSnapshot = SourceSnapshot(
            sourceID: sourceID,
            observedAt: now,
            accounts: taggedAccounts,
            quotas: quotas,
            plans: plans,
            activeAccounts: active
        )
        aggregator.observe(sourceSnapshot)
        if let busy = activity.busy, busy != previousBusy {
            aggregator.markBusy(busy, at: now)
        }
        sourceHealth[sourceID] = .live(now)
        lastPoll = now
        recomputeConnection()
        refreshOutlook(now: now)
    }

    private func startAntigravityLoop(source: SourceConfig) {
        let sourceID = source.id
        let cli = AntigravityCLI(sourceID: sourceID, executablePath: source.cliPath)
        let interval = max(30, source.pollSeconds ?? Self.antigravityInterval)
        sourceHealth[sourceID] = .connecting
        aggregator.setHealth(.connecting, for: sourceID)
        sourceLoops[sourceID] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollAntigravity(sourceID: sourceID, cli: cli)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func pollAntigravity(sourceID: String, cli: AntigravityCLI) async {
        let now = Date()
        let previous = aggregator.snapshots[sourceID]?.quotas ?? [:]
        do {
            let snapshot = try await cli.poll(now: now, previousQuotas: previous)
            for (accountID, windows) in snapshot.quotas {
                recordQuotaSamples(windows, account: accountID, at: now)
            }
            aggregator.observe(snapshot)
            sourceHealth[sourceID] = .live(now)
            lastPoll = now
            recomputeConnection()
            refreshOutlook(now: now)
        } catch {
            let message = String(describing: error)
            sourceHealth[sourceID] = .failed(message)
            aggregator.setHealth(.failed(message), for: sourceID)
            recomputeConnection()
        }
    }

    private func startMachineLoop(source: SourceConfig, client: MachineClient) {
        let sourceID = source.id
        let interval = max(3, source.pollSeconds ?? 10)
        sourceHealth[sourceID] = .connecting
        sourceLoops[sourceID] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollMachine(source: source, client: client)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func pollMachine(source: SourceConfig, client: MachineClient) async {
        let now = Date()
        do {
            let snap = try await client.snapshot()
            let remoteHistory = (try? await client.history(hours: 6, maxPoints: 120)) ?? []
            let sample = MachineSample(
                observedAt: snap.observedAt,
                cpuPercent: snap.cpuPercent,
                memoryUsedBytes: snap.memoryUsedBytes,
                memoryTotalBytes: snap.memoryTotalBytes,
                load1m: snap.load1m
            )
            try? historyStore?.recordMachineSamples(remoteHistory.isEmpty ? [sample] : remoteHistory, machineID: source.id)
            let combinedHistory = (try? historyStore?.machineSamples(machineID: source.id, since: now.addingTimeInterval(-6 * 3600))) ?? remoteHistory
            machinesBySource[source.id] = MachineState(id: source.id, name: source.name, snapshot: snap, history: combinedHistory)
            sourceHealth[source.id] = .live(now)
            lastPoll = now
            recomputeConnection()
        } catch {
            sourceHealth[source.id] = .failed(Self.describe(error))
            recomputeConnection()
        }
    }

    private func startCreditLoop(source: SourceConfig, client: CreditClient) {
        let sourceID = source.id
        let interval = max(60, source.pollSeconds ?? 300)
        sourceHealth[sourceID] = .connecting
        sourceLoops[sourceID] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollCredits(source: source, client: client)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func pollCredits(source: SourceConfig, client: CreditClient) async {
        let now = Date()
        let ledger = (try? historyStore?.creditLedger(for: source.id)) ?? []
        do {
            let snap = try await client.fetch(now: now, ledger: ledger)
            creditsBySource[source.id] = snap
            sourceHealth[source.id] = .live(now)
            lastPoll = now
            recomputeConnection()
        } catch {
            sourceHealth[source.id] = .failed(Self.describe(error))
            recomputeConnection()
        }
    }

    /// Adds a purchased credit top-up to the local SQLite ledger for a cloud credit source.
    func addCreditTopUp(sourceID: String, dollars: Double, note: String?) {
        guard sample == nil, dollars != 0 else { return }
        let entry = CreditLedgerEntry(sourceID: sourceID, timestamp: Date(), amountDollars: dollars, note: note)
        try? historyStore?.addCreditLedgerEntry(entry)
        if let source = sources.first(where: { $0.id == sourceID }) {
            let token = try? KeychainItem.secret(for: source.id, key: "token").read()
            let client = CreditClient(source: source, apiKey: token)
            Task { await self.pollCredits(source: source, client: client) }
        }
    }

    private func recordQuotaSamples(_ windows: [QuotaWindow], account: AccountID, at date: Date) {
        let samples = windows.map { QuotaSample(account: account, observedAt: date, window: $0) }
        do {
            try historyStore?.recordIfChanged(samples)
            historyStoreProblem = nil
        } catch {
            historyStoreProblem = "Could not store a quota reading: \(error)"
        }
    }

    private func recomputeConnection() {
        let states = sources.filter(\.enabled).compactMap { sourceHealth[$0.id] }
        if states.isEmpty {
            connection = .notConfigured
        } else if states.contains(where: \.isLive) {
            connection = .live
        } else if states.contains(.connecting) {
            connection = .connecting
        } else if let message = states.compactMap(\.errorMessage).first {
            connection = .failed(message)
        } else {
            connection = .notConfigured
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

    func save(
        hubURL url: URL?,
        managementKey key: String?,
        usageKeeperURL keeperURL: URL?,
        usageKeeperPassword password: String?,
        antigravityEnabled: Bool = false,
        antigravityCLIPath: String? = nil
    ) throws {
        var config = try configStore.load()
        config.hub = url.map(Config.Service.init(url:))
        config.usageKeeper = keeperURL.map(Config.Service.init(url:))

        var updatedSources = (config.sources ?? []).filter { $0.kind != .cliProxy && $0.kind != .antigravity }
        if let url {
            updatedSources.insert(.cliProxy(id: "hub", url: url, usageKeeperURL: keeperURL), at: 0)
        }
        if antigravityEnabled {
            updatedSources.append(.antigravity(id: "antigravity", cliPath: antigravityCLIPath))
        }
        config.sources = updatedSources.isEmpty ? nil : updatedSources

        try configStore.save(config)
        if let key, !key.isEmpty { try KeychainItem.managementKey.write(key) }
        if let password, !password.isEmpty { try KeychainItem.usageKeeperPassword.write(password) }
        start()
    }

    /// Saves or creates one source directly from the unified Infinite Canvas Studio, storing any
    /// provided secrets in the login Keychain. Returns an error message on failure, else nil.
    func upsertSource(_ source: SourceConfig, secrets: [String: String]) -> String? {
        guard sample == nil else { return nil }
        do {
            var config = try configStore.load()
            var list = config.resolvedSources
            if let index = list.firstIndex(where: { $0.id == source.id }) {
                list[index] = source
            } else {
                list.append(source)
            }
            config.sources = list
            if source.kind == .cliProxy, source.id == "hub" {
                config.hub = source.url.map(Config.Service.init(url:))
                config.usageKeeper = source.usageKeeperURL.map(Config.Service.init(url:))
            }
            try configStore.save(config)
            for (key, value) in secrets where !value.isEmpty {
                if source.id == "hub", key == "management-key" {
                    try KeychainItem.managementKey.write(value)
                } else if source.id == "hub", key == "usage-keeper-password" {
                    try KeychainItem.usageKeeperPassword.write(value)
                } else {
                    try KeychainItem.secret(for: source.id, key: key).write(value)
                }
            }
            start()
            return nil
        } catch {
            return String(describing: error)
        }
    }

    func deleteSource(_ id: String) {
        guard sample == nil else { return }
        do {
            var config = try configStore.load()
            var list = config.resolvedSources
            list.removeAll { $0.id == id }
            config.sources = list
            if id == "hub" {
                config.hub = nil
                config.usageKeeper = nil
            }
            try configStore.save(config)
            start()
        } catch {
            poolProblem = "Could not remove source: \(error.localizedDescription)"
        }
    }

    func upsertPool(_ pool: Config.Pool) -> String? {
        guard sample == nil else { return nil }
        do {
            var config = try configStore.load()
            var list = config.pools ?? []
            if let index = list.firstIndex(where: { $0.id == pool.id }) {
                list[index] = pool
            } else {
                list.append(pool)
            }
            config.pools = list
            try configStore.save(config)
            poolConfig = list
            outlookAt = nil
            refreshOutlook(now: Date())
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func deletePool(_ id: String) {
        guard sample == nil else { return }
        do {
            var config = try configStore.load()
            var list = config.pools ?? []
            list.removeAll { $0.id == id }
            for i in list.indices where list[i].overflow == id { list[i].overflow = nil }
            config.pools = list
            try configStore.save(config)
            poolConfig = list
            outlookAt = nil
            refreshOutlook(now: Date())
        } catch {
            poolProblem = "Could not remove pool: \(error.localizedDescription)"
        }
    }

    func setPoolOverflow(_ poolID: String, to overflowID: String?) {
        guard sample == nil else { return }
        if let existing = pools.first(where: { $0.id == poolID }) {
            let updated = Config.Pool(
                id: existing.id,
                name: existing.name,
                short: existing.short,
                accounts: existing.accounts.map(\.rawValue),
                overflow: overflowID == poolID ? nil : overflowID,
                localLogs: existing.localLogs
            )
            _ = upsertPool(updated)
        }
    }

    /// Usage Keeper sync is optional; without it, local quota self-bookkeeping still learns patterns.
    private func startUsageKeeperSync() {
        history?.stop()
        history = nil
        guard let url = usageKeeperURL, let store = historyStore else { return }
        do {
            guard let password = try KeychainItem.usageKeeperPassword.read() else { return }
            let sync = HistorySync(store: store, client: UsageKeeperClient(api: UsageKeeperAPI(baseURL: url), password: password))
            history = sync
            sync.start()
        } catch {
            historyStoreProblem = "Could not read the Usage Keeper password: \(error)"
        }
    }

    /// Replays the history and counts its use off the main actor; the menu keeps the last outlook
    /// and stats meanwhile.
    private func refreshOutlook(now: Date) {
        guard let store = historyStore, !computingOutlook else { return }
        if let outlookAt, now.timeIntervalSince(outlookAt) < Self.outlookInterval { return }
        computingOutlook = true
        let outlook = Outlook(pools: pools, accounts: accounts, quotas: aggregator.quotas, settings: accountSettings, calendar: .current)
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
