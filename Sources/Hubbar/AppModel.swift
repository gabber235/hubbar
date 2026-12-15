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
    private(set) var sourceHealth: [String: SourceHealth] = [:] {
        didSet {
            for (id, health) in sourceHealth {
                if case let .live(at) = health { lastSeen[id] = at }
            }
        }
    }
    /// When each source last answered.
    private(set) var lastSeen: [String: Date] = [:]
    private(set) var sources: [SourceConfig] = []
    private(set) var aggregator = SourceAggregator()
    private(set) var machinesBySource: [String: MachineState] = [:]
    private(set) var creditsBySource: [String: CreditSnapshot] = [:]
    private(set) var historySyncs: [String: HistorySync] = [:]
    private(set) var historyStoreProblem: String?
    private(set) var outlooks: [String: PoolOutlook] = [:]
    private(set) var stats: [String: PoolStats] = [:]
    /// What the menu bar and menu show. The studio binds to it directly; every change that differs
    /// from the file is written back to it.
    var layout = Layout.standard {
        didSet { saveLayoutIfChanged() }
    }
    /// The layout as the file holds it, so loading it does not write it back.
    private var savedLayout = Layout.standard
    private(set) var layoutProblem: String?
    private(set) var poolProblem: String?
    /// The budgets as the config holds them, before hubbar adds a pool for each account in none.
    private(set) var budgets: [Config.Budget] = []
    private var poolOrder: [String] = []
    private var accountOrder: [String] = []
    private var accountSettings: [String: Config.AccountSettings] = [:]
    private var outlookAt: Date?
    private var computingOutlook = false
    /// The alerts on now, and the ids already told, kept across launches so each is told once.
    private(set) var alerts: [StudioAlert] = []
    private var heldAlerts = Set(UserDefaults.standard.stringArray(forKey: AppModel.heldAlertsKey) ?? [])
    private static let heldAlertsKey = "heldAlerts"
    /// Tells the person about an alert that just came on.
    var tell: ((StudioAlert) -> Void)?
    /// When the last poll finished; relative times in the menu count from it.
    private(set) var lastPoll = Date()

    private var historyStore: HistoryStore?
    private var hubActivity: [String: Activity] = [:]
    private var quotaFetchedAt: [AccountID: Date] = [:]
    private var machinePrunedAt: [String: Date] = [:]
    private var sourceLoops: [String: Task<Void, Never>] = [:]
    private var outlookTask: Task<Void, Never>?
    private var generation = 0
    private let configStore = ConfigStore()
    /// Fixed sample data shown instead of live sources, for recording the real window (`--look`).
    /// Nothing is read from or written to the config, the Keychain or the history then.
    private let sample: MenuContent?

    init(sample: MenuContent? = nil, sampleBudgets: [Config.Budget] = []) {
        self.sample = sample
        if let sample {
            layout = sample.layout
            savedLayout = sample.layout
            budgets = sampleBudgets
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
    /// Retain 7 days of cached machine metrics in SQLite.
    private static let machineRetention: TimeInterval = 7 * 86_400

    var accounts: [Account] { aggregator.orderedAccounts(customOrder: accountOrder) }
    var pools: [Pool] {
        Pool.resolve(budgets: budgets, accounts: sample?.accounts ?? accounts, order: sample == nil ? poolOrder : nil)
    }
    var machines: [MachineState] { machinesBySource.keys.sorted().compactMap { machinesBySource[$0] } }
    var credits: [CreditSnapshot] { creditsBySource.keys.sorted().compactMap { creditsBySource[$0] } }

    var content: MenuContent {
        if var sample {
            sample.layout = layout
            sample.pools = pools
            return sample
        }
        var content = MenuContent(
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
        content.lastSeen = lastSeen
        return content
    }

    private var combinedProblem: String? {
        if let problem = historySyncs.values.compactMap(\.problem).first { return problem }
        if let problem = historyStoreProblem { return problem }
        // If at least one source is live, surface a failing sibling source quietly in the banner.
        if connection == .live {
            for source in sources where source.enabled {
                if case let .failed(message) = sourceHealth[source.id] {
                    let age = lastSeen[source.id].map { " Its numbers are from \(ageWords(since: $0, now: Date()))." } ?? ""
                    return "\(source.displayName): \(message)\(age)"
                }
            }
        }
        return nil
    }

    func syncHistoryNow() {
        for sync in historySyncs.values {
            sync.syncNow()
        }
    }

    func start() {
        guard sample == nil else { return }
        stopAllLoops()
        do {
            let config = try configStore.load()
            savedLayout = try LayoutStore().load()
            layout = savedLayout
            budgets = config.resolvedBudgets
            poolOrder = config.poolOrder ?? []
            accountOrder = config.accountOrder ?? []
            accountSettings = config.accounts ?? [:]
            sources = config.resolvedSources

            aggregator = SourceAggregator()
            machinesBySource = [:]
            creditsBySource = [:]
            sourceHealth = [:]
            hubActivity = [:]
            quotaFetchedAt = [:]
            machinePrunedAt = [:]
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
        generation &+= 1
        for task in sourceLoops.values { task.cancel() }
        sourceLoops = [:]
        outlookTask?.cancel()
        outlookTask = nil
        computingOutlook = false
        for sync in historySyncs.values { sync.stop() }
        historySyncs = [:]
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
                guard let url = source.url else {
                    sourceHealth[source.id] = .failed("The hub's address is missing or not one hubbar can use. Check it in the editor.")
                    continue
                }
                do {
                    let key = try KeychainItem.secret(for: source.id, key: "management-key").read()
                        ?? (source.id == "hub" ? try KeychainItem.managementKey.read() : nil)
                    guard let key, !key.isEmpty else {
                        sourceHealth[source.id] = .failed("No management key yet. Paste it in the editor.")
                        continue
                    }
                    startedAny = true
                    startCLIProxyLoop(source: source, client: HubClient(api: HubAPI(baseURL: url, managementKey: key)))
                } catch {
                    sourceHealth[source.id] = .failed("Can't read the key from the Keychain: \(error.localizedDescription)")
                }

            case .antigravity:
                startedAny = true
                startAntigravityLoop(source: source)

            case .machine:
                guard let url = source.url else {
                    sourceHealth[source.id] = .failed("hubbar-node's address is missing or not one hubbar can use. Check it in the editor.")
                    continue
                }
                do {
                    let token = try KeychainItem.secret(for: source.id, key: "token").read()
                    startedAny = true
                    startMachineLoop(source: source, client: MachineClient(baseURL: url, token: token))
                } catch {
                    sourceHealth[source.id] = .failed("Can't read the key from the Keychain: \(error.localizedDescription)")
                }

            case .cloudCredits:
                do {
                    let token = try KeychainItem.secret(for: source.id, key: "token").read()
                    startedAny = true
                    startCreditLoop(source: source, client: CreditClient(source: source, apiKey: token))
                } catch {
                    sourceHealth[source.id] = .failed("Can't read the key from the Keychain: \(error.localizedDescription)")
                }

            default:
                continue
            }
        }

        if !startedAny && sourceHealth.isEmpty {
            connection = .notConfigured
        } else {
            recomputeConnection()
        }
    }

    private func namespacedAccountID(_ id: AccountID, sourceID: String) -> AccountID {
        sourceID == "hub" ? id : AccountID(rawValue: "\(sourceID):\(id.rawValue)")
    }

    private func startCLIProxyLoop(source: SourceConfig, client: HubClient) {
        let sourceID = source.id
        let gen = generation
        sourceHealth[sourceID] = .connecting
        aggregator.setHealth(.connecting, for: sourceID)
        hubActivity[sourceID] = Activity()
        sourceLoops[sourceID] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollCLIProxy(sourceID: sourceID, client: client, generation: gen)
                try? await Task.sleep(for: Self.accountsInterval)
            }
        }
    }

    private func pollCLIProxy(sourceID: String, client: HubClient, generation gen: Int) async {
        guard gen == self.generation, !Task.isCancelled else { return }
        var activity = hubActivity[sourceID] ?? Activity()
        do {
            let snapshot = try await client.snapshot()
            guard gen == self.generation, !Task.isCancelled else { return }
            activity.observe(snapshot)
            hubActivity[sourceID] = activity
        } catch {
            guard gen == self.generation, !Self.isCancellation(error) else { return }
            let message = describe(error, sourceID: sourceID)
            sourceHealth[sourceID] = .failed(message)
            aggregator.setHealth(.failed(message), for: sourceID)
            recomputeConnection()
            return
        }

        let now = Date()
        var quotas = aggregator.snapshots[sourceID]?.quotas ?? [:]
        var plans = aggregator.snapshots[sourceID]?.plans ?? [:]

        for account in activity.ordered {
            guard gen == self.generation, !Task.isCancelled else { return }
            let scopedID = namespacedAccountID(account.id, sourceID: sourceID)
            let interval = account.id == activity.busy ? Self.busyQuotaInterval : Self.quotaInterval
            if let fetched = quotaFetchedAt[scopedID], now.timeIntervalSince(fetched) < interval { continue }
            quotaFetchedAt[scopedID] = now

            if plans[scopedID] == nil, let plan = try? await client.plan(for: account) {
                plans[scopedID] = plan
            }
            if let usage = try? await client.usage(for: account) {
                quotas[scopedID] = usage.windows
                if let plan = usage.plan { plans[scopedID] = plan }
                recordQuotaSamples(usage.windows, account: scopedID, at: now)
            } else if quotas[scopedID] == nil, let stored = try? historyStore?.lastKnownWindows(account: scopedID, now: now), !stored.isEmpty {
                quotas[scopedID] = stored
            }
        }

        guard gen == self.generation, !Task.isCancelled else { return }
        let taggedAccounts = activity.ordered.map { account in
            Account(
                id: namespacedAccountID(account.id, sourceID: sourceID),
                provider: account.provider,
                label: account.label,
                status: account.status,
                requestsServed: account.requestsServed,
                recentRequests: account.recentRequests,
                sourceID: sourceID
            )
        }
        let active = Set(activity.lastGrown.map { namespacedAccountID($0, sourceID: sourceID) })
        let sourceSnapshot = SourceSnapshot(
            sourceID: sourceID,
            observedAt: now,
            accounts: taggedAccounts,
            quotas: quotas,
            plans: plans,
            activeAccounts: active
        )
        aggregator.observe(sourceSnapshot)
        sourceHealth[sourceID] = .live(now)
        lastPoll = now
        recomputeConnection()
        refreshOutlook(now: now)
    }

    private func startAntigravityLoop(source: SourceConfig) {
        let sourceID = source.id
        let gen = generation
        let cli = AntigravityCLI(sourceID: sourceID, executablePath: source.cliPath)
        let interval = max(30, source.pollSeconds ?? Self.antigravityInterval)
        sourceHealth[sourceID] = .connecting
        aggregator.setHealth(.connecting, for: sourceID)
        sourceLoops[sourceID] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollAntigravity(sourceID: sourceID, cli: cli, generation: gen)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func pollAntigravity(sourceID: String, cli: AntigravityCLI, generation gen: Int) async {
        guard gen == self.generation, !Task.isCancelled else { return }
        let now = Date()
        let previous = aggregator.snapshots[sourceID]?.quotas ?? [:]
        do {
            let snapshot = try await cli.poll(now: now, previousQuotas: previous)
            guard gen == self.generation, !Task.isCancelled else { return }
            for (accountID, windows) in snapshot.quotas {
                recordQuotaSamples(windows, account: accountID, at: now)
            }
            aggregator.observe(snapshot)
            sourceHealth[sourceID] = .live(now)
            lastPoll = now
            recomputeConnection()
            refreshOutlook(now: now)
        } catch {
            guard gen == self.generation, !Self.isCancellation(error) else { return }
            let message = describe(error, sourceID: sourceID)
            sourceHealth[sourceID] = .failed(message)
            aggregator.setHealth(.failed(message), for: sourceID)
            recomputeConnection()
        }
    }

    private func startMachineLoop(source: SourceConfig, client: MachineClient) {
        let sourceID = source.id
        let gen = generation
        let interval = max(3, source.pollSeconds ?? 10)
        sourceHealth[sourceID] = .connecting
        sourceLoops[sourceID] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollMachine(source: source, client: client, generation: gen)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func pollMachine(source: SourceConfig, client: MachineClient, generation gen: Int) async {
        guard gen == self.generation, !Task.isCancelled else { return }
        let now = Date()
        let existing = machinesBySource[source.id]
        let needsBackfill = existing == nil || (existing?.history.last.map { now.timeIntervalSince($0.observedAt) > 60 } ?? true)
        let shouldPrune = machinePrunedAt[source.id].map { now.timeIntervalSince($0) >= 3600 } ?? true

        do {
            let snap = try await client.snapshot()
            guard gen == self.generation, !Task.isCancelled else { return }
            let sample = MachineSample(
                observedAt: snap.observedAt,
                cpuPercent: snap.cpuPercent,
                memoryUsedBytes: snap.memoryUsedBytes,
                memoryTotalBytes: snap.memoryTotalBytes,
                load1m: snap.load1m
            )
            let remoteHistory: [MachineSample]
            if needsBackfill {
                remoteHistory = (try? await client.history(hours: 6, maxPoints: 120)) ?? []
            } else {
                remoteHistory = []
            }
            guard gen == self.generation, !Task.isCancelled else { return }

            let toRecord = remoteHistory.isEmpty ? [sample] : remoteHistory
            let store = historyStore
            let machineID = source.id
            let cutoff = now.addingTimeInterval(-6 * 3600)
            let retentionCutoff = now.addingTimeInterval(-Self.machineRetention)

            let (combinedHistory, storeErr): ([MachineSample], String?) = await Task.detached(priority: .utility) {
                guard let store else { return (toRecord, nil) }
                do {
                    try store.recordMachineSamples(toRecord, machineID: machineID)
                    if shouldPrune {
                        try store.pruneMachineSamples(olderThan: retentionCutoff)
                    }
                    let samples = try store.machineSamples(machineID: machineID, since: cutoff)
                    return (samples, nil)
                } catch {
                    return (toRecord, "Could not update machine history: \(error)")
                }
            }.value

            guard gen == self.generation, !Task.isCancelled else { return }
            if shouldPrune && storeErr == nil {
                machinePrunedAt[source.id] = now
            }
            if let storeErr {
                historyStoreProblem = storeErr
            }
            machinesBySource[source.id] = MachineState(id: source.id, name: source.name, snapshot: snap, history: combinedHistory)
            sourceHealth[source.id] = .live(now)
            lastPoll = now
            recomputeConnection()
            checkAlerts(now: now)
        } catch {
            guard gen == self.generation, !Self.isCancellation(error) else { return }
            sourceHealth[source.id] = .failed(describe(error, sourceID: source.id))
            recomputeConnection()
        }
    }

    private func startCreditLoop(source: SourceConfig, client: CreditClient) {
        let sourceID = source.id
        let gen = generation
        let interval = max(60, source.pollSeconds ?? 300)
        sourceHealth[sourceID] = .connecting
        sourceLoops[sourceID] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollCredits(source: source, client: client, generation: gen)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func pollCredits(source: SourceConfig, client: CreditClient, generation gen: Int) async {
        guard gen == self.generation, !Task.isCancelled else { return }
        let now = Date()
        let ledger: [CreditLedgerEntry]
        do {
            ledger = try historyStore?.creditLedger(for: source.id) ?? []
        } catch {
            historyStoreProblem = "Could not read credit ledger: \(error)"
            ledger = []
        }
        do {
            let snap = try await client.fetch(now: now, ledger: ledger)
            guard gen == self.generation, !Task.isCancelled else { return }
            creditsBySource[source.id] = snap
            sourceHealth[source.id] = .live(now)
            lastPoll = now
            recomputeConnection()
        } catch {
            guard gen == self.generation, !Self.isCancellation(error) else { return }
            sourceHealth[source.id] = .failed(describe(error, sourceID: source.id))
            recomputeConnection()
        }
    }

    /// Adds a purchased credit top-up to the local SQLite ledger for a cloud credit source.
    /// Returns an error description on persistence failure, else nil.
    func addCreditTopUp(sourceID: String, dollars: Double, note: String?) -> String? {
        guard sample == nil, dollars != 0 else { return nil }
        guard let store = historyStore else {
            return "Local history store is unavailable."
        }
        let entry = CreditLedgerEntry(sourceID: sourceID, timestamp: Date(), amountDollars: dollars, note: note)
        do {
            try store.addCreditLedgerEntry(entry)
        } catch {
            let message = "Could not save credit top-up: \(error.localizedDescription)"
            historyStoreProblem = message
            return message
        }
        if let source = sources.first(where: { $0.id == sourceID }) {
            let gen = generation
            let token = (try? KeychainItem.secret(for: source.id, key: "token").read())
            let client = CreditClient(source: source, apiKey: token)
            Task { await self.pollCredits(source: source, client: client, generation: gen) }
        }
        return nil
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

    /// Gives a pool's budget a new name and short name. A pool hubbar made for a lone account is
    /// written to the config as a budget of that one account, so it keeps its name.
    func rename(_ pool: Pool, name: String, short: String) {
        guard sample == nil else { return }
        let renamed = Config.Budget.saving(pool, name: name, short: short.isEmpty ? nil : short, in: budgets)
        poolProblem = saveBudgets(renamed, failure: "Could not save the budget's name")
    }

    /// Tries a source once as the editor holds it, with a typed secret or the saved one.
    func testSource(_ source: SourceConfig, secrets: [String: String]) async -> SourceCheck {
        let key = source.kind == .cliProxy ? "management-key" : "token"
        var secret = secrets[key].flatMap { $0.isEmpty ? nil : $0 }
        if secret == nil {
            secret = try? KeychainItem.secret(for: source.id, key: key).read()
        }
        if secret == nil, source.id == "hub", key == "management-key" {
            secret = try? KeychainItem.managementKey.read()
        }
        return await SourceCheck.run(source, secret: secret)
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

    /// Removes a source and its secrets. Returns why it could not, or nil.
    func deleteSource(_ id: String) -> String? {
        guard sample == nil else { return "The sample keeps its sources." }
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
            // Clean up Keychain secrets belonging to the removed source.
            for key in ["token", "management-key", "usage-keeper-password"] {
                try? KeychainItem.secret(for: id, key: key).delete()
            }
            if id == "hub" {
                try? KeychainItem.managementKey.delete()
                try? KeychainItem.usageKeeperPassword.delete()
            }
            start()
            return nil
        } catch {
            return "Could not remove source: \(error.localizedDescription)"
        }
    }

    /// Replaces every configured budget at once, as studio wires, panels and undo do. Budgets that
    /// cannot work are refused with the reason. In `--look` the change stays in memory. Returns an
    /// error message on failure.
    func replaceBudgets(_ budgets: [Config.Budget]) -> String? {
        if let problem = Config.Budget.problem(in: budgets) { return problem }
        guard sample == nil else {
            self.budgets = budgets
            return nil
        }
        return saveBudgets(budgets, failure: "Could not save the budgets")
    }

    /// Writes `budgets` to the config, which turns a file that still has pools into budgets, and
    /// replays the forecast. The pool order follows steps the change renumbers, in the same save.
    /// Returns the error message on failure.
    private func saveBudgets(_ budgets: [Config.Budget], failure: String) -> String? {
        do {
            var config = try configStore.load()
            config.budgets = budgets
            let order = poolOrder.remappingPools(StepRenumbering.map(from: self.budgets, to: budgets))
            if order != poolOrder { config.poolOrder = order.isEmpty ? nil : order }
            try configStore.save(config)
            self.budgets = budgets
            poolOrder = order
            outlookAt = nil
            refreshOutlook(now: Date())
            return nil
        } catch {
            return "\(failure): \(error.localizedDescription)"
        }
    }

    func reorderPools(_ ids: [String]) {
        guard sample == nil else { return }
        do {
            var config = try configStore.load()
            config.poolOrder = ids.isEmpty ? nil : ids
            try configStore.save(config)
            poolOrder = ids
            poolProblem = nil
        } catch {
            poolProblem = "Could not save budget order: \(error.localizedDescription)"
        }
    }

    func reorderAccounts(_ ids: [String]) {
        guard sample == nil else { return }
        do {
            var config = try configStore.load()
            config.accountOrder = ids.isEmpty ? nil : ids
            try configStore.save(config)
            accountOrder = ids
            poolProblem = nil
        } catch {
            poolProblem = "Could not save account order: \(error.localizedDescription)"
        }
    }

    /// Usage Keeper sync is optional; starts one sync loop per enabled CLIProxy source with a
    /// configured Usage Keeper URL. Without it, local quota self-bookkeeping still learns patterns.
    private func startUsageKeeperSync() {
        for sync in historySyncs.values { sync.stop() }
        historySyncs = [:]
        guard let store = historyStore else { return }

        for source in sources where source.enabled && source.kind == .cliProxy {
            guard let url = source.usageKeeperURL else { continue }
            do {
                let password = try KeychainItem.secret(for: source.id, key: "usage-keeper-password").read()
                    ?? (source.id == "hub" ? try KeychainItem.usageKeeperPassword.read() : nil)
                guard let password, !password.isEmpty else { continue }
                let sync = HistorySync(
                    store: store,
                    client: UsageKeeperClient(api: UsageKeeperAPI(baseURL: url), password: password)
                )
                historySyncs[source.id] = sync
                sync.start()
            } catch {
                historyStoreProblem = "Could not read the Usage Keeper password for \(source.displayName): \(error)"
            }
        }
    }

    /// Replays the history and counts its use off the main actor; the menu keeps the last outlook
    /// and stats meanwhile.
    private func refreshOutlook(now: Date) {
        guard let store = historyStore, !computingOutlook else { return }
        if let outlookAt, now.timeIntervalSince(outlookAt) < Self.outlookInterval { return }
        computingOutlook = true
        let gen = generation
        var outlook = Outlook(pools: pools, accounts: accounts, quotas: aggregator.quotas, settings: accountSettings, calendar: .current)
        outlook.credits = creditsBySource.compactMapValues(\.remainingDollars)
        outlook.creditsSpentToday = creditsBySource.mapValues(\.spentTodayDollars)
        outlookTask = Task.detached(priority: .utility) {
            let result = Result { (try outlook.compute(store: store, now: now), try outlook.stats(store: store, now: now)) }
            await MainActor.run {
                guard gen == self.generation, !Task.isCancelled else { return }
                self.computingOutlook = false
                if case let .success((outlooks, stats)) = result {
                    self.outlooks = outlooks
                    self.stats = stats
                    self.outlookAt = now
                    self.checkAlerts(now: now)
                }
            }
        }
    }

    /// Looks at what is on alert now, and tells the person about each alert that just came on.
    /// Sample data never tells anyone.
    func checkAlerts(now: Date) {
        let current = AlertWatch.current(budgets: budgets, outlooks: outlooks, sources: sources, machines: machines, now: now, held: heldAlerts)
        let (tellNow, held) = AlertWatch.fresh(current, held: heldAlerts)
        alerts = current
        guard sample == nil else { return }
        if held != heldAlerts {
            heldAlerts = held
            UserDefaults.standard.set(held.sorted(), forKey: Self.heldAlertsKey)
        }
        tellNow.forEach { tell?($0) }
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        if Task.isCancelled || error is CancellationError { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        return false
    }

    /// The words for what went wrong with a source, by the source's settings.
    private func describe(_ error: any Error, sourceID: String) -> String {
        let source = sources.first { $0.id == sourceID } ?? SourceConfig(id: sourceID, kind: SourceConfig.Kind(rawValue: ""))
        return SourceProblem.describe(error, source: source)
    }
}
