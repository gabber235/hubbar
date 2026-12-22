import Foundation
import Observation

/// Everything hubbar does behind its windows: holds the config, reads every source, keeps the
/// history, forecasts, and watches for alerts. The app shows what it publishes and asks it for
/// changes; everything it reaches outside itself comes in through `Dependencies`.
@MainActor
@Observable
public final class HubbarEngine {
    public struct Dependencies: Sendable {
        public var config: ConfigStore
        public var secrets: SourceSecrets
        public var openHistory: @Sendable () throws -> HistoryStore
        /// Adds this Mac's own logs to the history, once.
        public var importLogs: @Sendable (HistoryStore) throws -> Void
        public var alertMemory: AlertMemory
        public var clock: AppClock
        public var transport: Transport
        public var runCommand: AntigravityCLI.CommandRunner

        public init(
            config: ConfigStore,
            secrets: SourceSecrets,
            openHistory: @escaping @Sendable () throws -> HistoryStore,
            importLogs: @escaping @Sendable (HistoryStore) throws -> Void,
            alertMemory: AlertMemory,
            clock: AppClock,
            transport: @escaping Transport,
            runCommand: @escaping AntigravityCLI.CommandRunner
        ) {
            self.config = config
            self.secrets = secrets
            self.openHistory = openHistory
            self.importLogs = importLogs
            self.alertMemory = alertMemory
            self.clock = clock
            self.transport = transport
            self.runCommand = runCommand
        }

        /// The person's own config, Keychain, history and network.
        public static func live() -> Dependencies {
            Dependencies(
                config: ConfigStore(),
                secrets: SourceSecrets(store: LoginKeychain()),
                openHistory: { try HistoryStore(file: HistoryStore.defaultFile()) },
                importLogs: { try LocalLogImport().runIfNeeded(into: $0) },
                alertMemory: .userDefaults,
                clock: .system,
                transport: URLSession.shared.transport,
                runCommand: AntigravityCLI.runProcess
            )
        }
    }

    /// What the sources say now, put together once per change.
    public struct Readings: Equatable, Sendable {
        /// In the person's order, then busiest first.
        public var accounts: [Account] = []
        public var busy: AccountID?
        public var quotas: [AccountID: [QuotaWindow]] = [:]
        public var plans: [AccountID: String] = [:]
        public var savedResets: [AccountID: SavedResets] = [:]
        public var pools: [Pool] = []
        public var machines: [MachineState] = []
        public var credits: [CreditSnapshot] = []
        public var health: [String: SourceHealth] = [:]
        public var lastSeen: [String: Date] = [:]
    }

    public private(set) var config = Config()
    public private(set) var readings = Readings()
    public private(set) var outlooks: [String: PoolOutlook] = [:]
    public private(set) var stats: [String: PoolStats] = [:]
    public private(set) var alerts: [StudioAlert] = []
    /// When a source last answered; relative times count from it.
    public private(set) var lastPoll: Date
    /// Whether a refresh the person asked for still waits for a source.
    public var refreshing: Bool { !awaited.isEmpty }
    /// Why the last change of a budget or an order was not saved.
    public private(set) var editProblem: String?
    /// Tells the person about an alert that just came on.
    @ObservationIgnored public var tell: ((StudioAlert) -> Void)?

    /// Why the config could not be read when hubbar started.
    private var configProblem: String?
    /// Secrets of sources removed since the start, for a removal that is undone.
    private var putAway: [String: [String: String]] = [:]
    /// Why this Mac's history could not be opened or written, by source; under "" for all.
    private var historyProblems: [String: String] = [:]
    private var syncs: [String: HistorySync] = [:]
    /// The sources a refresh still waits for.
    private var awaited: Set<String> = []

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var history: HistoryStore?
    @ObservationIgnored private var recorder: HistoryRecorder?
    @ObservationIgnored private var aggregator = SourceAggregator()
    @ObservationIgnored private var pollers: [String: SourcePoller] = [:]
    @ObservationIgnored private let forecast = ForecastRunner()
    @ObservationIgnored private var heldAlerts: Set<String>

    public init(_ dependencies: Dependencies) {
        self.dependencies = dependencies
        lastPoll = dependencies.clock.now()
        heldAlerts = dependencies.alertMemory.load()
    }

    // MARK: What is shown

    /// How the sources do as a whole: live when any is, and idle when there is none to read.
    public var health: SourceHealth {
        if let configProblem { return .failed(configProblem) }
        let all = config.sources.filter(\.enabled).compactMap { readings.health[$0.id] }
        return all.first(where: \.isLive)
            ?? all.first { $0 == .connecting }
            ?? all.first { $0.errorMessage != nil }
            ?? .idle
    }

    /// The one problem worth telling beside live numbers: the history's, or that of a source that
    /// fails while another works.
    public var problem: String? {
        if let problem = syncs.values.compactMap(\.problem).first ?? historyProblems.min(by: { $0.key < $1.key })?.value { return problem }
        guard health.isLive else { return nil }
        for source in config.sources where source.enabled {
            guard let message = readings.health[source.id]?.errorMessage else { continue }
            let age = readings.lastSeen[source.id].map { " Its numbers are from \(ageWords(since: $0, now: dependencies.clock.now()))." } ?? ""
            return "\(source.displayName): \(message)\(age)"
        }
        return nil
    }

    // MARK: Running

    public func start() {
        do {
            let config = try dependencies.config.load()
            for source in config.sources {
                for secret in SourceKinds.adapter(for: source.kind)?.declaration.secrets ?? [] {
                    dependencies.secrets.moveOld(secret.key, of: source.id)
                }
            }
            configProblem = nil
            apply(config)
        } catch {
            configProblem = String(describing: error)
        }
    }

    /// Takes over `config`. Only sources that differ, or are named in `changed`, start anew; the
    /// others go on with all they know.
    private func apply(_ config: Config, changed: Set<String> = []) {
        self.config = config
        openHistory()
        let wanted = Dictionary(config.sources.filter(\.enabled).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in Set(readings.health.keys).union(pollers.keys) where changed.contains(id) || pollers[id]?.source != wanted[id] {
            stopReading(id)
        }
        for source in config.sources where wanted[source.id] == source && pollers[source.id] == nil {
            startReading(source)
        }
        publish()
    }

    /// Reads every source and its history now instead of at its own pace, and tries again what
    /// could not be read at all: the config, or a source whose key was locked away.
    public func refresh() {
        if configProblem != nil { return start() }
        let running = pollers
        apply(config)
        for poller in running.values { poller.readNow() }
        awaited = Set(pollers.keys)
        syncHistoryNow()
    }

    private func openHistory() {
        guard history == nil else { return }
        do {
            let store = try dependencies.openHistory()
            history = store
            recorder = HistoryRecorder(store: store)
            historyProblems[""] = nil
        } catch {
            historyProblems[""] = "Could not open the local history store: \(error)"
        }
    }

    private func startReading(_ source: SourceConfig) {
        guard let kind = SourceKinds.adapter(for: source.kind) else { return }
        let secrets: [String: String]
        do {
            secrets = try savedSecrets(of: source, kind: kind)
        } catch {
            aggregator.setHealth(.failed("Can't read the key from the Keychain: \(error.localizedDescription)"), for: source.id)
            return
        }
        let adapter = kind.init(source: source, secrets: secrets, access: access(history: history))
        let poller = SourcePoller(source: source, adapter: adapter, clock: dependencies.clock, recorder: recorder) { [weak self] outcome in
            self?.take(outcome, from: source.id)
        }
        pollers[source.id] = poller
        aggregator.setHealth(.connecting, for: source.id)
        poller.readNow()
        if let client = adapter.requestLog, let history {
            let sync = HistorySync(store: history, client: client, clock: dependencies.clock, importLogs: dependencies.importLogs)
            syncs[source.id] = sync
            sync.start()
        }
    }

    private func stopReading(_ id: String) {
        pollers.removeValue(forKey: id)?.stop()
        syncs.removeValue(forKey: id)?.stop()
        historyProblems[id] = nil
        aggregator.remove(sourceID: id)
        awaited.remove(id)
    }

    private func take(_ outcome: SourcePoller.Outcome, from id: String) {
        awaited.remove(id)
        switch outcome {
        case let .answered(snapshot):
            aggregator.observe(snapshot)
            if historyProblems[id] != snapshot.historyProblem { historyProblems[id] = snapshot.historyProblem }
            lastPoll = snapshot.observedAt
            publish()
            refreshForecast()
            checkAlerts()
        case let .failed(message):
            // What it said before stays; its age says how old that is.
            aggregator.setHealth(.failed(message), for: id)
            publish()
        }
    }

    private func publish() {
        let accounts = aggregator.orderedAccounts(customOrder: config.accountOrder)
        let next = Readings(
            accounts: accounts,
            busy: aggregator.busy,
            quotas: aggregator.quotas,
            plans: aggregator.plans,
            savedResets: aggregator.savedResets,
            pools: Pool.resolve(budgets: config.budgets, accounts: accounts, order: config.poolOrder),
            machines: aggregator.machines,
            credits: aggregator.credits,
            health: aggregator.health,
            lastSeen: aggregator.lastSeen
        )
        if next != readings { readings = next }
    }

    private func refreshForecast() {
        guard let history else { return }
        forecast.refresh(store: history, now: dependencies.clock.now()) { [self] in
            var outlook = Outlook(pools: readings.pools, accounts: readings.accounts, quotas: readings.quotas, settings: config.accounts ?? [:], calendar: .current)
            let credits = Dictionary(readings.credits.map { ($0.sourceID, $0) }, uniquingKeysWith: { first, _ in first })
            outlook.credits = credits.compactMapValues(\.remainingDollars)
            outlook.creditsSpentToday = credits.mapValues(\.spentTodayDollars)
            return outlook
        } done: { [self] outlooks, stats in
            self.outlooks = outlooks
            self.stats = stats
            checkAlerts()
        }
    }

    private func checkAlerts() {
        let current = AlertWatch.current(
            budgets: config.budgets, outlooks: outlooks, sources: config.sources, machines: readings.machines,
            now: dependencies.clock.now(), held: heldAlerts
        )
        let (fresh, held) = AlertWatch.fresh(current, held: heldAlerts)
        if alerts != current { alerts = current }
        if held != heldAlerts {
            heldAlerts = held
            dependencies.alertMemory.save(held)
        }
        for alert in fresh { tell?(alert) }
    }

    // MARK: Sources

    /// Saves a source, new or changed, with the secrets typed for it, and starts reading it anew.
    /// Returns why it could not, or nil.
    public func upsertSource(_ source: SourceConfig, secrets: [String: String]) -> String? {
        do {
            var config = try dependencies.config.load()
            if let index = config.sources.firstIndex(where: { $0.id == source.id }) {
                config.sources[index] = source
            } else {
                config.sources.append(source)
            }
            for (key, value) in secrets where !value.isEmpty {
                try dependencies.secrets.write(value, key, of: source.id)
            }
            try dependencies.config.save(config)
            configProblem = nil
            apply(config, changed: [source.id])
            refreshForecast()
            return nil
        } catch {
            return String(describing: error)
        }
    }

    /// Replaces every source at once, in the order given. Returns why it could not, or nil. The
    /// secrets of a source that goes leave the Keychain with it, and come back if it does before
    /// hubbar quits, so removing a source can be undone.
    public func replaceSources(_ sources: [SourceConfig]) -> String? {
        do {
            var config = try dependencies.config.load()
            let before = Set(config.sources.map(\.id)), after = Set(sources.map(\.id))
            for source in sources where !before.contains(source.id) {
                for (key, value) in putAway[source.id] ?? [:] { try dependencies.secrets.write(value, key, of: source.id) }
            }
            let gone = config.sources.filter { !after.contains($0.id) }
            config.sources = sources
            try dependencies.config.save(config)
            for source in gone {
                if let kind = SourceKinds.adapter(for: source.kind), let secrets = try? savedSecrets(of: source, kind: kind), !secrets.isEmpty {
                    putAway[source.id] = secrets
                }
                for key in Set(SourceKinds.all.flatMap { $0.declaration.secrets.map(\.key) }) {
                    try? dependencies.secrets.delete(key, of: source.id)
                }
            }
            for id in after.subtracting(before) { putAway[id] = nil }
            configProblem = nil
            apply(config, changed: after.subtracting(before))
            refreshForecast()
            return nil
        } catch {
            return "Could not save the sources: \(error.localizedDescription)"
        }
    }

    /// Removes a source and its secrets. Returns why it could not, or nil.
    public func deleteSource(_ id: String) -> String? {
        do {
            return try replaceSources(dependencies.config.load().sources.filter { $0.id != id })
        } catch {
            return "Could not save the sources: \(error.localizedDescription)"
        }
    }

    /// Tries a source once as an editor holds it, with the secrets typed there or the saved ones.
    public func testSource(_ source: SourceConfig, secrets typed: [String: String]) async -> SourceCheck {
        let saved = SourceKinds.adapter(for: source.kind).flatMap { try? savedSecrets(of: source, kind: $0) } ?? [:]
        let secrets = saved.merging(typed.filter { !$0.value.isEmpty }) { _, typed in typed }
        return await SourceCheck.run(source, secrets: secrets, access: access(history: nil), now: dependencies.clock.now())
    }

    /// Adds a purchase to a credits source's ledger. Returns why it could not, or nil.
    public func addCreditTopUp(sourceID: String, dollars: Double, note: String?) -> String? {
        guard dollars != 0 else { return nil }
        guard let history else { return "Local history store is unavailable." }
        do {
            try history.addCreditLedgerEntry(CreditLedgerEntry(sourceID: sourceID, timestamp: dependencies.clock.now(), amountDollars: dollars, note: note))
        } catch {
            let message = "Could not save credit top-up: \(error.localizedDescription)"
            historyProblems[sourceID] = message
            return message
        }
        pollers[sourceID]?.readNow()
        return nil
    }

    public func syncHistoryNow() {
        for sync in syncs.values { sync.syncNow() }
    }

    private func savedSecrets(of source: SourceConfig, kind: any SourceAdapter.Type) throws -> [String: String] {
        var secrets: [String: String] = [:]
        for secret in kind.declaration.secrets {
            secrets[secret.key] = try dependencies.secrets.read(secret.key, of: source.id)
        }
        return secrets
    }

    private func access(history: HistoryStore?) -> SourceAccess {
        SourceAccess(transport: dependencies.transport, runCommand: dependencies.runCommand, history: history)
    }

    // MARK: Budgets and orders

    /// Replaces every budget at once. Budgets that cannot work are refused with the reason.
    public func replaceBudgets(_ budgets: [Config.Budget]) -> String? {
        if let problem = Config.Budget.problem(in: budgets) { return problem }
        return saveBudgets(budgets, failure: "Could not save the budgets")
    }

    /// Gives a pool's budget a new name and short name. A lone account's pool becomes a budget of
    /// that one account, so it keeps its name.
    public func rename(_ pool: Pool, name: String, short: String) {
        let renamed = Config.Budget.saving(pool, name: name, short: short.isEmpty ? nil : short, in: config.budgets)
        editProblem = saveBudgets(renamed, failure: "Could not save the budget's name")
    }

    public func reorderPools(_ ids: [String]) {
        editProblem = edit(failure: "Could not save budget order") { $0.poolOrder = ids.isEmpty ? nil : ids }
    }

    public func reorderAccounts(_ ids: [String]) {
        editProblem = edit(failure: "Could not save account order") { $0.accountOrder = ids.isEmpty ? nil : ids }
    }

    /// The pool order follows steps the change renumbers, in the same save.
    private func saveBudgets(_ budgets: [Config.Budget], failure: String) -> String? {
        let renumbered = StepRenumbering.map(from: config.budgets, to: budgets)
        return edit(failure: failure) { config in
            config.budgets = budgets
            let order = config.poolOrder?.remappingPools(renumbered) ?? []
            config.poolOrder = order.isEmpty ? nil : order
        }
    }

    /// Changes the config as the file holds it now, so what was edited there by hand stays.
    private func edit(failure: String, _ change: (inout Config) -> Void) -> String? {
        do {
            var config = try dependencies.config.load()
            change(&config)
            try dependencies.config.save(config)
            configProblem = nil
            apply(config)
            refreshForecast()
            return nil
        } catch {
            return "\(failure): \(error.localizedDescription)"
        }
    }
}
