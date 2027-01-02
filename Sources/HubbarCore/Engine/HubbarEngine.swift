import Foundation
import Observation

/// Everything hubbar does behind its windows: holds the config, reads every source, keeps the
/// history, forecasts, and watches for alerts. The app shows what it publishes and asks it for
/// changes; everything it reaches outside itself comes in through `Dependencies`.
@MainActor
@Observable
public final class HubbarEngine {
    public struct Dependencies: Sendable {
        var evaluation: PredictionEvaluation?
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
        public static func live(transport: @escaping Transport = URLSession.shared.transport) -> Dependencies {
            var dependencies = Dependencies(
                config: ConfigStore(),
                secrets: SourceSecrets(store: LoginKeychain()),
                openHistory: { try HistoryStore(file: HistoryStore.defaultFile()) },
                importLogs: { try LocalLogImport().runIfNeeded(into: $0) },
                alertMemory: .userDefaults,
                clock: .system,
                transport: transport,
                runCommand: AntigravityCLI.runProcess
            )
            if let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                dependencies.evaluation = PredictionEvaluation(
                    file: cache.appending(path: "hubbar-evaluation/evidence.sqlite"),
                    logs: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/sessions"),
                    clock: dependencies.clock)
            }
            return dependencies
        }
    }

    /// Why a change could not be made, in words for the person.
    public struct Refusal: LocalizedError, Equatable, Sendable {
        public let message: String
        public var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    /// Who asks for a change.
    public enum Editor: Sendable { case person, agent }

    /// What the sources say now, put together once per change.
    public struct Readings: Equatable, Sendable {
        /// In the person's order, then busiest first.
        public var accounts: [Account] = []
        public var busy: AccountID?
        public var quotas: [AccountID: [QuotaWindow]] = [:]
        public var plans: [AccountID: String] = [:]
        public var savedResets: [AccountID: SavedResets] = [:]
        public var spareCredits: [AccountID: SpareCredits] = [:]
        public var pools: [Pool] = []
        public var machines: [MachineState] = []
        public var credits: [CreditSnapshot] = []
        public var health: [String: SourceHealth] = [:]
        public var lastSeen: [String: Date] = [:]

        /// Nothing read yet.
        public static let empty = Readings()
    }

    public private(set) var config = Config()
    public private(set) var readings = Readings()
    public private(set) var outlooks: [String: PoolOutlook] = [:]
    public private(set) var stats: [String: PoolStats] = [:]
    public private(set) var alerts: [Alert] = []
    /// When a source last answered; relative times count from it.
    public private(set) var lastPoll: Date
    /// Whether a refresh the person asked for still waits for a source.
    public var refreshing: Bool { !awaited.isEmpty }
    /// Why the last change of a budget or an order was not saved.
    public private(set) var editProblem: String?
    /// Tells the person about an alert that just came on.
    @ObservationIgnored public var tell: ((Alert) -> Void)?

    /// Why the config could not be read when hubbar started.
    private var configProblem: String?
    /// Why this Mac's history could not be opened or written, by source; under "" for all.
    private var historyProblems: [String: String] = [:]
    private var syncs: [String: HistorySync] = [:]
    /// The sources a refresh still waits for.
    private var awaited: Set<String> = []

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored public private(set) var history: HistoryStore?
    @ObservationIgnored private var recorder: HistoryRecorder?
    @ObservationIgnored private var aggregator = SourceAggregator()
    @ObservationIgnored private var pollers: [String: SourcePoller] = [:]
    @ObservationIgnored private var quotaTimes: [AccountID: Date] = [:]
    @ObservationIgnored private(set) var evaluationReport: PredictionEvaluation.Report?
    @ObservationIgnored private let forecast = ForecastRunner()
    @ObservationIgnored private var heldAlerts: Set<String>
    @ObservationIgnored private var isSettled = false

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
            settle(config)
            apply(config)
        } catch {
            configProblem = String(describing: error)
        }
    }

    /// Gives keys from before they had an address the one in use. Tried until the Keychain lets it, and
    /// with the config as it was, so no change can bring an address of its own along.
    private func settle(_ config: Config) {
        guard !isSettled else { return }
        isSettled = (try? dependencies.secrets.settle(config.sources)) != nil
    }

    /// Takes over `config`. Only sources that differ, or are named in `changed`, start anew; the
    /// others go on with all they know.
    private func apply(_ config: Config, changed: Set<String> = []) {
        if !self.config.sources.isEmpty { settle(self.config) }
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

    /// Comes back once every machine has answered or failed for the first time. What is put together
    /// from all of them would leave out the slow ones before that.
    public func machinesAnswered() async {
        let waits = Observations { [weak self] in
            guard let self else { return false }
            return config.sources.contains { $0.enabled && $0.kind == .machine && readings.health[$0.id] == .connecting }
        }
        for await isWaiting in waits where !isWaiting { return }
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
            if let moved = error as? KeyMoved {
                aggregator.setHealth(.failed(moved.localizedDescription), for: source.id)
                return
            }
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
            if source.id == SourceConfig.firstHubID, dependencies.evaluation != nil {
                sync.observed = { [weak self] batch in self?.evaluate(batch) }
            }
            syncs[source.id] = sync
            sync.start()
        }
    }

    private func stopReading(_ id: String) {
        pollers.removeValue(forKey: id)?.stop()
        syncs.removeValue(forKey: id)?.stop()
        if id == SourceConfig.firstHubID {
            quotaTimes.removeAll()
            evaluate(nil)
        }
        historyProblems[id] = nil
        aggregator.remove(sourceID: id)
        awaited.remove(id)
    }

    private func take(_ outcome: SourcePoller.Outcome, from id: String) {
        awaited.remove(id)
        switch outcome {
        case let .answered(snapshot):
            aggregator.observe(snapshot)
            if id == SourceConfig.firstHubID {
                for account in snapshot.freshQuotas { quotaTimes[account] = snapshot.observedAt }
            }
            if historyProblems[id] != snapshot.historyProblem { historyProblems[id] = snapshot.historyProblem }
            lastPoll = snapshot.observedAt
            publish()
            refreshForecast()
            checkAlerts()
        case let .failed(message):
            // What it said before stays; its age says how old that is.
            if id == SourceConfig.firstHubID { quotaTimes.removeAll() }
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
            spareCredits: aggregator.spareCredits,
            pools: Pool.resolve(budgets: config.budgets, accounts: accounts, order: config.poolOrder),
            machines: aggregator.machines,
            credits: aggregator.credits,
            health: aggregator.health,
            lastSeen: aggregator.lastSeen
        )
        if next != readings { readings = next }
    }

    /// Evaluation has no write path to forecasts, alerts or provider routing.
    private func evaluate(_ batch: [UsageEvent]?) {
        guard let evaluation = dependencies.evaluation else { return }
        let now = dependencies.clock.now()
        let frame = PredictionEvaluation.Frame(
            pools: readings.pools, accounts: readings.accounts.filter { $0.sourceID == SourceConfig.firstHubID },
            quotas: readings.quotas, observed: quotaTimes,
            balances: readings.credits.filter { readings.health[$0.sourceID]?.isLive == true })
        Task { [weak self] in
            let report = try? await evaluation.observe(frame, batch: batch, arrived: now)
            self?.evaluationReport = report
        }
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
    ///
    /// A person who changes an address means the saved key to go there too, if it could go to the old
    /// one. An agent can only have a key go there that it gives along; the others wait for the person.
    public func upsertSource(_ source: SourceConfig, secrets: [String: String], by who: Editor = .person) -> String? {
        do {
            let old = try dependencies.config.load()
            var config = old
            if let index = config.sources.firstIndex(where: { $0.id == source.id }) {
                config.sources[index] = source
            } else {
                config.sources.append(source)
            }
            let typed = secrets.filter { !$0.value.isEmpty }
            let following = who == .agent ? [] : old.sources.first { $0.id == source.id }.map { dependencies.secrets.following(from: $0, to: source) } ?? []
            // Without a new key the Keychain is not needed, so a locked one stops no other edit.
            try save(config, over: old, secretsOf: typed.isEmpty ? [] : [source.id]) { _ in
                for (key, value) in typed { try dependencies.secrets.write(value, key, of: source.id) }
            } after: { _ in
                // A locked Keychain stops no edit that brings no key: its keys then wait for the person.
                do { try dependencies.secrets.allow(Array(typed.keys) + following, for: source) } catch { if !typed.isEmpty { throw error } }
            }
            configProblem = nil
            apply(config, changed: [source.id])
            refreshForecast()
            return nil
        } catch {
            return "Could not save the source: \(error.localizedDescription)"
        }
    }

    /// Lets the keys of a source go to `address`, if that is where it sends them now.
    public func allowKeys(of id: String, at address: String) throws {
        reload()
        guard let source = config.sources.first(where: { $0.id == id }) else { return }
        try dependencies.secrets.allow(SourceKinds.adapter(for: source.kind)?.declaration.secrets.map(\.key) ?? [], for: source, at: address)
        apply(config, changed: [id])
    }

    /// Takes over what was changed in the file by hand. One that can't be read changes nothing.
    public func reload() {
        guard configProblem == nil, let config = try? dependencies.config.load(), config != self.config else { return }
        apply(config)
    }

    /// Replaces every source at once, in the order given. The secrets of a source that goes leave the
    /// Keychain with it and are given back here, for whoever can undo this: a source that comes back
    /// gets its own from `removed`, and only from there. When any of it fails, nothing changes.
    public func replaceSources(_ sources: [SourceConfig], restoring removed: RemovedSecrets = RemovedSecrets()) -> Result<RemovedSecrets, Refusal> {
        do {
            let old = try dependencies.config.load()
            var config = old
            config.sources = sources
            let before = Set(old.sources.map(\.id)), after = Set(sources.map(\.id))
            let gone = before.subtracting(after), new = after.subtracting(before)
            let returning = removed.bySource.filter { new.contains($0.key) }
            let had = try save(config, over: old, secretsOf: gone.union(returning.keys)) { change in
                for (id, secrets) in returning { try change.set(secrets, of: id) }
            } after: { change in
                for id in gone { try change.set([:], of: id) }
            }
            configProblem = nil
            apply(config, changed: new)
            refreshForecast()
            return .success(RemovedSecrets(had.filter { gone.contains($0.key) }))
        } catch {
            return .failure(Refusal("Could not save the sources: \(error.localizedDescription)"))
        }
    }

    /// Saves `config` and changes the secrets of some sources with it, or changes nothing. A source
    /// has its secrets before the file names it and until it no longer does. Returns what they were.
    @discardableResult
    private func save(
        _ config: Config, over old: Config, secretsOf ids: Set<String>,
        before: (SecretChange) throws -> Void, after: (SecretChange) throws -> Void = { _ in }
    ) throws -> [String: [String: String]] {
        let change = try SecretChange(dependencies.secrets, of: ids)
        var saved = false
        do {
            try before(change)
            try dependencies.config.save(config)
            saved = true
            try after(change)
            return change.before
        } catch {
            let lost = change.takeBack().map { id in (old.sources + config.sources).first { $0.id == id }?.displayName ?? id }
            var words = [error.localizedDescription]
            if !lost.isEmpty { words.append("The key of \(lost.joined(separator: " and ")) could not be put back. Paste it again under Connections.") }
            if saved {
                do { try dependencies.config.save(old) } catch { words.append("The old sources could not be put back: \(error.localizedDescription)") }
            }
            throw Refusal(words.joined(separator: " "))
        }
    }

    /// Tries a source once as the person has it in an editor, with the secrets typed there or the saved
    /// ones. An address they typed they ask for themselves; one that was saved needs to be allowed.
    public func testSource(_ source: SourceConfig, secrets typed: [String: String]) async -> SourceCheck {
        let saved = SourceKinds.adapter(for: source.kind)?.declaration.secrets.reduce(into: [String: String]()) { found, secret in
            let isSaved = config.sources.contains { SourceSecrets.address(of: secret.key, in: $0) == SourceSecrets.address(of: secret.key, in: source) && $0.id == source.id }
            found[secret.key] = isSaved ? try? dependencies.secrets.read(secret.key, for: source) : try? dependencies.secrets.read(secret.key, of: source.id)
        } ?? [:]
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
            secrets[secret.key] = try dependencies.secrets.read(secret.key, for: source)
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

    /// The budgets in the order their pools stand, with what they can be made of.
    public var budgetsShown: BudgetsShown {
        let places = Dictionary(readings.pools.enumerated().compactMap { index, pool in pool.budget.map { ($0, index) } }, uniquingKeysWith: min)
        return BudgetsShown(
            budgets: config.budgets.enumerated().sorted { (places[$0.element.id] ?? .max, $0.offset) < (places[$1.element.id] ?? .max, $1.offset) }.map(\.element),
            accounts: readings.accounts.map { .init(id: $0.id.rawValue, name: $0.label) },
            credits: config.sources.filter { $0.kind == .cloudCredits }.map { .init(id: $0.id, name: $0.displayName) }
        )
    }

    /// Replaces every budget, and has them stand in the order given. Accounts of no budget keep their
    /// places when the order stays as it was, and come after the budgets otherwise.
    public func setBudgets(_ budgets: [Config.Budget]) throws {
        let old = budgetsShown.budgets.map(\.id), new = budgets.map(\.id)
        guard Set(new).count == new.count else { throw Refusal("Two budgets have the same id.") }
        if let problem = replaceBudgets(budgets) { throw Refusal(problem) }
        guard new.filter(old.contains) != old.filter(new.contains) else { return }
        let steps = budgets.flatMap { budget in budget.steps.enumerated().filter(\.element.holdsRoom).map { Pool.stepID(budget: budget.id, index: $0.offset) } }
        reorderPools(steps + readings.pools.map(\.id).filter { !steps.contains($0) })
        if let editProblem { throw Refusal(editProblem) }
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
