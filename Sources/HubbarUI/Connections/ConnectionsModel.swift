import Foundation
import HubbarCore
import Observation

/// What the Connections page can ask for. Keys go one way: in.
@MainActor
public struct ConnectionsActions {
    let all: () -> [ConnectionShown]
    let problem: () -> String?
    let kinds: [ConnectionKind]
    /// Looks at everything again.
    let look: () async -> Void
    let save: (_ part: String, _ values: [String: String], _ secrets: [String: String]) async throws -> Void
    let add: (_ kind: String, _ values: [String: String], _ secrets: [String: String]) async throws -> Void
    let allow: (_ part: String, _ address: String) async throws -> Void
    let remove: (_ part: String) async throws -> Void
    let turn: (_ part: String, _ on: Bool) async throws -> Void
    let read: (_ part: String) async -> Void
    let budgets: () -> BudgetsShown
    let setBudgets: ([Config.Budget]) throws -> Void

    public init(
        all: @escaping () -> [ConnectionShown], problem: @escaping () -> String? = { nil }, kinds: [ConnectionKind], look: @escaping () async -> Void,
        save: @escaping (_ part: String, _ values: [String: String], _ secrets: [String: String]) async throws -> Void,
        add: @escaping (_ kind: String, _ values: [String: String], _ secrets: [String: String]) async throws -> Void,
        allow: @escaping (_ part: String, _ address: String) async throws -> Void, remove: @escaping (_ part: String) async throws -> Void,
        turn: @escaping (_ part: String, _ on: Bool) async throws -> Void, read: @escaping (_ part: String) async -> Void,
        budgets: @escaping () -> BudgetsShown, setBudgets: @escaping ([Config.Budget]) throws -> Void
    ) {
        self.all = all
        self.problem = problem
        self.kinds = kinds
        self.look = look
        self.save = save
        self.add = add
        self.allow = allow
        self.remove = remove
        self.turn = turn
        self.read = read
        self.budgets = budgets
        self.setBudgets = setBudgets
    }
}

/// The Connections page: what is open, and what was typed and not saved yet.
@MainActor @Observable
public final class ConnectionsModel {
    /// What was typed for one part or for a new one, by field.
    struct Draft: Equatable {
        var values: [String: String] = [:]
        var secrets: [String: String] = [:]

        var isEmpty: Bool { values.isEmpty && secrets.values.allSatisfy(\.isEmpty) }
    }

    enum Open: Equatable {
        case connection(String)
        /// Choosing what to add, or filling it in.
        case adding(String?)
    }

    @ObservationIgnored private let actions: ConnectionsActions
    private(set) var open: Open?
    private var drafts: [String: Draft] = [:]
    /// What went wrong with the last change of a part.
    private(set) var troubles: [String: String] = [:]
    /// The parts that are being changed or read.
    private(set) var busy: Set<String> = []

    public init(_ actions: ConnectionsActions) { self.actions = actions }

    public var all: [ConnectionShown] { actions.all() }
    var problem: String? { actions.problem() }
    var kinds: [ConnectionKind] { actions.kinds }
    /// What the person has to fill in or allow.
    public var waiting: [ConnectionShown.Part] { all.flatMap(\.parts).filter(\.isWaiting) }

    var opened: ConnectionShown? { if case let .connection(id) = open { all.first { $0.id == id } } else { nil } }

    public func isShowing(_ id: String) -> Bool { open == .connection(id) }

    public func show(_ id: String) { open = open == .connection(id) ? nil : .connection(id) }

    /// Opens the connection a program reads by this name. Whether there is one.
    @discardableResult
    public func show(named name: String) -> Bool {
        guard let one = all.first(where: { $0.names.first == name }) ?? all.first(where: { $0.names.contains(name) }) else { return false }
        open = .connection(one.id)
        return true
    }

    public func add(_ kind: String? = nil) { open = .adding(kind) }
    func close() { open = nil }
    public func look() async { await actions.look() }

    // MARK: Typing

    func draft(_ id: String) -> Draft { drafts[id] ?? Draft() }

    func text(_ field: ConnectionShown.Field, of id: String) -> String { field.input == .secret ? draft(id).secrets[field.id] ?? "" : draft(id).values[field.id] ?? field.value }

    func isReplacing(_ field: ConnectionShown.Field, of id: String) -> Bool { draft(id).secrets[field.id] != nil }

    func type(_ text: String, _ field: ConnectionShown.Field, of id: String) {
        var draft = draft(id)
        if field.input == .secret { draft.secrets[field.id] = text } else { draft.values[field.id] = text == field.value ? nil : text }
        drafts[id] = draft
    }

    func drop(_ id: String) { (drafts[id], troubles[id]) = (nil, nil) }

    /// Whether all that is needed is filled in or typed.
    func isComplete(_ fields: [ConnectionShown.Field], of id: String) -> Bool {
        fields.allSatisfy { field in !field.isRequired || (field.input == .secret ? field.isSet && !isReplacing(field, of: id) : false) || !text(field, of: id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // MARK: Budgets

    var budgets: BudgetsShown { actions.budgets() }
    private(set) var budgetTrouble: String?
    /// The budgets before and after each change made here.
    private var budgetChanges: [(before: [Config.Budget], after: [Config.Budget])] = []
    /// Not when something else changed them since: that would be lost.
    var canUndoBudgets: Bool { budgetChanges.last?.after == budgets.budgets }

    /// Budgets are saved as they are changed, since each change is whole and can be taken back.
    func changeBudgets(_ change: ([Config.Budget]) -> [Config.Budget]) {
        let old = budgets.budgets, new = change(old)
        guard new != old else { return }
        if put(new) { budgetChanges.append((old, budgets.budgets)) }
    }

    func undoBudgets() { if canUndoBudgets, let last = budgetChanges.last, put(last.before) { budgetChanges.removeLast() } }

    private func put(_ budgets: [Config.Budget]) -> Bool {
        do {
            try actions.setBudgets(budgets)
            budgetTrouble = nil
            return true
        } catch {
            budgetTrouble = error.localizedDescription
            return false
        }
    }

    // MARK: Doing

    func save(_ id: String) async {
        let draft = draft(id)
        await perform(id) { [self] in
            try await actions.save(id, draft.values, draft.secrets.filter { !$0.value.isEmpty })
            drafts[id] = nil
        }
    }

    func add(_ kind: ConnectionKind) async {
        let draft = draft(kind.id)
        await perform(kind.id) { [self] in
            try await actions.add(kind.id, draft.values, draft.secrets.filter { !$0.value.isEmpty })
            drafts[kind.id] = nil
            open = all.last { $0.parts.contains { $0.isOn } && $0.id.hasPrefix("source:") && $0.title == kind.title }.map { .connection($0.id) }
        }
    }

    func allow(_ id: String, at address: String) async { await perform(id) { [self] in try await actions.allow(id, address) } }
    func turn(_ id: String, on: Bool) async { await perform(id) { [self] in try await actions.turn(id, on) } }
    func read(_ id: String) async { await perform(id) { [self] in await actions.read(id) } }

    func remove(_ id: String) async {
        await perform(id) { [self] in
            try await actions.remove(id)
            if opened == nil { open = nil }
        }
    }

    private func perform(_ id: String, _ body: () async throws -> Void) async {
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        do {
            try await body()
            troubles[id] = nil
        } catch { troubles[id] = error.localizedDescription }
    }
}
