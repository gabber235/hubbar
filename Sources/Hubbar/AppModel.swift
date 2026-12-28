import Foundation
import HubbarCore
import HubbarHost
import HubbarUI
import Observation

/// What the windows bind to: the engine's state as the menu's content, and the layout. With a
/// sample (`--look`) there is no engine: fixed data is shown and nothing of the person's config,
/// Keychain or history is read or written.
@MainActor
@Observable
final class AppModel {
    /// What the menu bar and menu show. The studio binds to it directly; every change that differs
    /// from the file is written back to it.
    var layout = Layout.standard {
        didSet { saveLayoutIfChanged() }
    }
    /// The shortcuts that work in any app; none in a `--look` launch.
    var shortcutsFromAnywhere: AnywhereShortcuts?
    /// A box the studio should go to, set by a menu row; the studio clears it once it is there.
    var studioBox: StudioSelection?
    private(set) var layoutProblem: String?
    /// Why the layout could not be read when hubbar started; nothing runs then.
    private var startProblem: String?

    private let engine: HubbarEngine?
    private var sample: (content: MenuContent, budgets: [Config.Budget])?
    /// The layout as the file holds it, so loading it does not write it back.
    @ObservationIgnored private var savedLayout = Layout.standard

    init(engine: HubbarEngine) {
        self.engine = engine
    }

    init(sample: MenuContent, budgets: [Config.Budget]) {
        engine = nil
        self.sample = (sample, budgets)
        layout = sample.layout
    }

    func start() {
        guard let engine else { return }
        do {
            savedLayout = try LayoutStore().load()
            layout = savedLayout
        } catch {
            startProblem = String(describing: error)
            return
        }
        engine.start()
    }

    var tell: ((StudioAlert) -> Void)? {
        get { engine?.tell }
        set { engine?.tell = newValue }
    }

    var budgets: [Config.Budget] { engine?.config.budgets ?? sample?.budgets ?? [] }
    var budgetProblem: String? { engine?.editProblem }

    var content: MenuContent {
        guard let engine else { return sampleContent }
        let readings = engine.readings
        var content = MenuContent(
            connection: startProblem.map { .failed($0) } ?? Self.connection(engine.health),
            accounts: readings.accounts,
            busy: readings.busy,
            quotas: readings.quotas,
            plans: readings.plans,
            now: engine.lastPoll,
            historyProblem: engine.problem,
            pools: readings.pools,
            outlooks: engine.outlooks,
            stats: engine.stats,
            layout: layout,
            sources: engine.config.sources,
            sourceHealth: readings.health,
            machines: readings.machines,
            credits: readings.credits
        )
        content.lastSeen = readings.lastSeen
        content.savedResets = readings.savedResets
        content.refreshing = engine.refreshing
        return content
    }

    /// Where what is read is set up; none in a `--look` launch.
    func desk(connections: Connections, actions: Actions) -> ConnectionDesk? { engine.map { ConnectionDesk(engine: $0, connections: connections, actions: actions) } }

    /// What programs can ask of hubbar itself.
    var ownSources: OwnSources {
        OwnSources(
            now: { [weak engine] in engine.map { .init(at: Date(), readings: $0.readings, outlooks: $0.outlooks, stats: $0.stats) } },
            history: { [weak engine] in engine?.history }
        )
    }

    /// Reads every source now. The sample has none to read.
    func refresh() { engine?.refresh() }

    private var sampleContent: MenuContent {
        guard let sample else { preconditionFailure("A model has an engine or a sample.") }
        var content = sample.content
        content.layout = layout
        content.pools = Pool.resolve(budgets: sample.budgets, accounts: content.accounts)
        return content
    }

    private static func connection(_ health: SourceHealth) -> MenuContent.Connection {
        switch health {
        case .idle: .notConfigured
        case .connecting: .connecting
        case .live: .live
        case let .failed(message): .failed(message)
        }
    }

    private func saveLayoutIfChanged() {
        guard engine != nil, layout != savedLayout else { return }
        do {
            try LayoutStore().save(layout)
            savedLayout = layout
            layoutProblem = nil
            startProblem = nil
        } catch {
            layoutProblem = "Could not save the layout: \(error.localizedDescription)"
        }
    }

    /// What the studio can ask for. The sample keeps its sources, and takes budgets in memory.
    var actions: StudioActions {
        StudioActions(
            upsertSource: { [engine] source, secrets in engine?.upsertSource(source, secrets: secrets) },
            replaceSources: { [engine] sources, removed in
                guard let engine else { return .failure(StudioRefusal("The sample keeps its sources.")) }
                return engine.replaceSources(sources, restoring: removed)
            },
            refresh: { [engine] in engine?.refresh() },
            renamePool: { [engine] pool, name, short in engine?.rename(pool, name: name, short: short) },
            replaceBudgets: { [self] budgets in replaceBudgets(budgets) },
            reorderPools: { [engine] ids in engine?.reorderPools(ids) },
            reorderAccounts: { [engine] ids in engine?.reorderAccounts(ids) },
            addCreditTopUp: { [engine] sourceID, dollars, note in engine?.addCreditTopUp(sourceID: sourceID, dollars: dollars, note: note) },
            syncNow: { [engine] in engine?.syncHistoryNow() },
            testSource: { [engine] source, secrets in
                await engine?.testSource(source, secrets: secrets) ?? SourceCheck(ok: false, words: "The sample keeps its sources.")
            }
        )
    }

    private func replaceBudgets(_ budgets: [Config.Budget]) -> String? {
        if let engine { return engine.replaceBudgets(budgets) }
        if let problem = Config.Budget.problem(in: budgets) { return problem }
        sample?.budgets = budgets
        return nil
    }
}
