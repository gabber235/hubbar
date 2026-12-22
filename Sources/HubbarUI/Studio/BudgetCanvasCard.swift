import HubbarCore
import SwiftUI

/// One budget on the studio canvas: its steps in order, each with what the forecast says. Selected,
/// the same card opens in place into the budget's editor, so the stack is changed where it is seen.
struct BudgetCanvasCard: View {
    nonisolated static let closedWidth: CGFloat = 280
    static let openWidth: CGFloat = 364

    let budget: Config.Budget
    /// Every budget, which each edit returns changed.
    let budgets: [Config.Budget]
    let content: MenuContent
    let open: Bool
    var picked = false
    let portY: CGFloat
    let onSelect: () -> Void
    /// Saves an edit as one undo step. The edit is applied to the budgets as the studio holds them
    /// when it lands, so a late edit never writes back a budget that went meanwhile.
    let edit: (@escaping ([Config.Budget]) -> [Config.Budget]) -> Void
    /// Opens the kinds of source to add, when no account is left for a budget.
    var addSource: () -> Void = {}
    let wire: WirePort

    @State private var name = ""
    @State private var short = ""
    @State private var note = ""
    @State private var adding = false
    /// Whether the name fields hold drafts of this budget's names.
    @State private var editing = false
    /// Which part of the open budget shows: its stack, its forecast, its alert or its note.
    @State var tab: Tab = .stack
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Field { case name, short, note }
    enum Tab { case stack, forecast, alerts, notes }

    /// The budget's alert when it is on now.
    private var activeAlert: StudioAlert? {
        content.alerts(budgets: budgets).first { $0.subject == .budget(budget.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if open { editor.environment(\.keyboardReach, true) } else { summary }
        }
        .frame(width: open ? Self.openWidth : Self.closedWidth, alignment: .leading)
        .cardFace(selected: open || picked)
        .modifier(ReadableWhenOpen(open: open))
        .ports(in: Palette.used, out: Palette.used, at: portY, wire)
        .onTapGesture { if !open { onSelect() } }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: open)
        .onChange(of: open, initial: true) { _, isOpen in
            if isOpen { startEditing() } else { finishEditing() }
        }
        .onChange(of: focus) { old, new in
            if old == .note, new != old { commitNote() } else if old != nil, new != old { commitNames() }
        }
        .onChange(of: tab) { old, _ in
            if old == .notes { commitNote() }
        }
        .onChange(of: [budget.name, budget.short ?? "", budget.note ?? ""]) {
            // Undo or redo changed the names or the note under the drafts: show what is saved
            // now, unless the person is typing in them.
            if editing, focus == nil { startEditing() }
        }
        .onDisappear(perform: finishEditing)
    }

    // MARK: Closed

    /// The one step of a budget that has no order to show.
    private var onlyPool: Pool? {
        guard budget.steps.count == 1, budget.steps[0].isAccounts, !budget.accountIDs.isEmpty else { return nil }
        return pool(ofStep: 0)
    }

    private func pool(ofStep index: Int) -> Pool? {
        content.pools.first { $0.id == Pool.stepID(budget: budget.id, index: index) }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(.letters(letters), budget.name, caption: caption, open: onSelect) {
                if let activeAlert { AlertBadge(alert: activeAlert) }
            }
            if let onlyPool {
                PoolLine(pool: onlyPool, content: content)
            } else {
                ForEach(Array(budget.steps.enumerated()), id: \.offset) { index, step in
                    stepLine(index: index, step: step)
                }
            }
        }
        .padding(14)
    }

    private var letters: String {
        budget.short.flatMap { $0.isEmpty ? nil : String($0.prefix(3)) } ?? Pool.initials(budget.name)
    }

    /// Whose accounts it holds when no step says so, or how its accounts are used.
    private var caption: Text? {
        if onlyPool != nil {
            let names = budget.accountIDs.map(content.accountName).joined(separator: ", ")
            return names == budget.name ? nil : Text(verbatim: names)
        }
        guard budget.accountIDs.count > 1 else { return nil }
        return Text(budget.usedTogether ? "Used together" : "Used in order")
    }

    private func stepLine(index: Int, step: Config.Budget.Step) -> some View {
        let words = words(for: index, step: step)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                number(index)
                Text(words.title).font(Scale.body).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                value(words)
            }
            if step.isAccounts, let pool = pool(ofStep: index) {
                PoolMeter(pool: pool, content: content).padding(.leading, 26)
            }
        }
    }

    @ViewBuilder
    private func value(_ words: StepWords) -> some View {
        if let value = words.value {
            Text(verbatim: value)
                .font(Scale.body.weight(.semibold))
                .foregroundStyle(words.tone.text)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func number(_ index: Int) -> some View {
        Text("\(index + 1)")
            .font(Scale.small.weight(.semibold))
            .foregroundStyle(Palette.caption)
            .frame(width: 18, height: 18)
            .background(Ground.tint, in: Circle())
    }

    // MARK: Open

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Tile(face: .letters(letters))
                TextField("Name", text: $name)
                    .fieldFace()
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("budget-name")
                    .focused($focus, equals: .name)
                    .onSubmit(finishNaming)
                TextField("Short", text: $short, prompt: Text(Pool.initials(name)))
                    .fieldFace()
                    .frame(width: 58)
                    .focused($focus, equals: .short)
                    .onSubmit(finishNaming)
                    .help("One to three letters for the menu bar")
                if let activeAlert { AlertBadge(alert: activeAlert) }
            }
            Segments("Part of the budget", selection: Binding(get: { tab }, set: { next in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { tab = next }
            }), [(.stack, "Stack"), (.forecast, "Forecast"), (.alerts, "Alerts"), (.notes, "Notes")])
            switch tab {
            case .stack: stack
            case .forecast: BudgetForecastPane(budget: budget, budgets: budgets, content: content)
            case .alerts: alertPane
            case .notes: notePane
            }
            Divider()
            footer
        }
        .padding(14)
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(budget.steps.enumerated()), id: \.offset) { index, step in
                    if index > 0 { handOver }
                    stepEditor(index: index, step: step)
                        .findable("step:\(index)")
                }
            }

            HStack(spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { adding.toggle() }
                } label: {
                    Label("Add to the stack", systemImage: adding ? "chevron.down" : "plus")
                }
                .buttonStyle(.studio())
                Spacer(minLength: 0)
                if budget.accountIDs.count > 1 {
                    Segments("Use", selection: Binding(
                        get: { budget.usedTogether },
                        set: { together in edit { together ? $0.usingTogether(budget.id) : $0.usingInOrder(budget.id) } }
                    ), fills: false, [(false, "In order"), (true, "Together")])
                }
            }

            if adding { addList.transition(.opacity) }

            Text(forecast.sentence(for: budget))
                .font(Scale.body)
                .foregroundStyle(Palette.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The budget's alert: whether it is on, how likely running out has to be, and whether it is
    /// on alert now.
    private var alertPane: some View {
        let alert = budget.shownAlert
        let own = [0.2, 0.5, 0.8].contains(alert.chance) ? [] : [alert.chance]
        return VStack(alignment: .leading, spacing: 14) {
            SwitchRow("Tell me before it runs out", id: "alert-switch", isOn: Binding(
                get: { alert.enabled },
                set: { on in edit { $0.settingAlert(Config.Budget.Alert(enabled: on, chance: alert.chance), in: budget.id) } }
            ))
            if alert.enabled {
                Setting("When running out is at least this likely", note: "One notification, then quiet until the forecast clears.") {
                    Segments("How likely", selection: Binding(
                        get: { alert.chance },
                        set: { chance in edit { $0.settingAlert(Config.Budget.Alert(enabled: alert.enabled, chance: chance), in: budget.id) } }
                    ), ([0.2, 0.5, 0.8] + own).sorted().map { ($0, "\(Int(($0 * 100).rounded()))%") })
                }
            }
            if let activeAlert {
                Label(activeAlert.detail, systemImage: "bell.fill")
                    .font(Scale.body)
                    .foregroundStyle(Palette.tightText)
                    .fixedSize(horizontal: false, vertical: true)
            } else if alert.enabled {
                Text("Not on alert now.").font(Scale.body).foregroundStyle(Palette.caption)
            }
        }
    }

    /// The budget's note, typed in place and saved when typing ends.
    private var notePane: some View {
        // The hidden copy of the text sizes the editor, which grows with the note rather than
        // scrolling: the canvas takes every scroll to pan.
        Text(note + "\n")
            .padding(.horizontal, 5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
            .hidden()
            .overlay {
                TextEditor(text: $note)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .focused($focus, equals: .note)
                    .accessibilityIdentifier("budget-note")
            }
            // Behind the editor, which is clear, so a click always meets the editor.
            .background(alignment: .topLeading) {
                if note.isEmpty {
                    Text("What it is for, who shares it, when it renews")
                        .foregroundStyle(Palette.caption)
                        .padding(.horizontal, 5)
                }
            }
            .fieldFace(focused: focus == .note)
    }

    private var footer: some View {
        HStack {
            Toggle("Count this Mac's logs", isOn: Binding(
                get: { budget.localLogs ?? false },
                set: { on in edit { $0.settingLocalLogs(on, in: budget.id) } }
            ))
            .toggleStyle(.checkbox)
            .reachable(press: { edit { $0.settingLocalLogs(budget.localLogs != true, in: budget.id) } })
            .font(Scale.body)
            .help("This Mac's Claude Code and Codex logs are this budget's history")
            Spacer()
            Button {
                // Drafts are dropped first, so nothing writes the budget back once it went.
                editing = false
                focus = nil
                edit { $0.deletingBudget(budget.id) }
            } label: {
                Label("Delete budget", systemImage: "trash").foregroundStyle(Palette.out)
            }
            .buttonStyle(.studio(.quiet))
        }
    }

    private var handOver: some View {
        HStack(spacing: 8) {
            Capsule().fill(Ground.control).frame(width: 2, height: 14)
            Text("then").font(Scale.small).foregroundStyle(Palette.caption)
        }
        .padding(.leading, 18)
        .padding(.vertical, 1)
        .accessibilityHidden(true)
    }

    private func stepEditor(index: Int, step: Config.Budget.Step) -> some View {
        let words = words(for: index, step: step)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                number(index)
                Text(words.title).font(Scale.body.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let detail = words.detail {
                    Text(detail).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1)
                }
                Spacer(minLength: 4)
                value(words)
                HStack(spacing: 0) {
                    if step.isAccounts, budget.steps.filter(\.isAccounts).count > 1 {
                        IconButton("chevron.up", "Use earlier", size: 20) {
                            edit { $0.movingStep(index, by: -1, in: budget.id) }
                        }
                        .disabled(!canMove(index, by: -1))
                        IconButton("chevron.down", "Use later", size: 20) {
                            edit { $0.movingStep(index, by: 1, in: budget.id) }
                        }
                        .disabled(!canMove(index, by: 1))
                    }
                    IconButton("xmark", "Remove this step", size: 20) {
                        edit { $0.removingStep(index, from: budget.id) }
                    }
                }
            }
            if case let .accounts(ids) = step, ids.count > 1 {
                ForEach(ids, id: \.self) { account($0, step: index) }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .background(Ground.well, in: Corner.shape(Corner.group))
        .outline(Corner.shape(Corner.group).strokeBorder(Ground.edge))
    }

    /// One of the accounts a step uses together.
    private func account(_ id: String, step: Int) -> some View {
        HStack(spacing: 4) {
            CutText(content.accountName(id)).font(Scale.body)
            Spacer(minLength: 4)
            IconButton("xmark", "Take \(content.accountName(id)) out of this step", size: 20) {
                edit { $0.removingAccount(id, fromStep: step, in: budget.id) }
            }
        }
        .padding(.leading, 26)
    }

    private func canMove(_ index: Int, by offset: Int) -> Bool {
        budgets.movingStep(index, by: offset, in: budget.id) != budgets
    }

    /// What can be added, listed in the card itself rather than a pop-up menu, so it stays where
    /// the stack is.
    private var addList: some View {
        let additions = budgets.additions(
            to: budget.id,
            accounts: content.accounts.map(\.id.rawValue),
            creditSources: content.sources.filter { $0.kind == .cloudCredits }.map(\.id)
        )
        return VStack(alignment: .leading, spacing: 1) {
            addSection("Accounts", additions.accounts.map { id in
                AddRow(id: id, name: content.accountName(id), detail: budgets.owner(ofAccount: id).map { "moves from \($0.name)" }, symbol: "person")
            }) { id in { $0.addingAccounts([id], to: budget.id) } }
            addSection("Credits", additions.credits.map { id in AddRow(id: id, name: content.sourceName(id), symbol: "creditcard") }) { id in
                { $0.addingCredits(id, to: budget.id) }
            }
            addSection("Another budget", additions.budgets.map { id in
                AddRow(id: id, name: budgets.budget(id)?.name ?? id, symbol: "arrow.turn.down.right")
            }) { id in { $0.addingBudget(id, to: budget.id) } }
            if additions == StackAdditions() {
                Note("No account is left to add. A new source brings more.")
                Button("Add a source", action: addSource).buttonStyle(.studio())
            }
        }
    }

    @ViewBuilder
    private func addSection(_ title: String, _ rows: [AddRow], change: @escaping (String) -> ([Config.Budget]) -> [Config.Budget]) -> some View {
        if !rows.isEmpty {
            Text(title).font(Scale.small.weight(.medium)).foregroundStyle(Palette.caption).padding(.top, 6).padding(.leading, 8)
            ForEach(rows, id: \.id) { row in
                Button {
                    adding = false
                    edit(change(row.id))
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: row.symbol).frame(width: 18).foregroundStyle(Palette.caption)
                        CutText(row.name)
                        Spacer(minLength: 6)
                        if let detail = row.detail {
                            Text(detail).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.studio(.quiet, fills: true))
                .accessibilityIdentifier("add:\(row.id)")
            }
        }
    }

    private struct AddRow {
        var id: String
        var name: String
        var detail: String?
        var symbol: String
    }

    // MARK: Words

    private struct StepWords {
        var title: String
        var detail: String?
        var value: String?
        var tone = Reading.Tone.plain
    }

    private func words(for index: Int, step: Config.Budget.Step) -> StepWords {
        switch step {
        case .accounts:
            let title = content.stepTitle(step, budgets: budgets)
            guard let pool = pool(ofStep: index) else { return StepWords(title: title) }
            return StepWords(title: title, value: content.answer(pool), tone: content.answerTone(pool))
        case .credits:
            let cost = forecast.cost(ofStep: index, in: budget)
            return StepWords(title: content.stepTitle(step, budgets: budgets), detail: open ? "pay as you go" : nil, value: cost.map { "about \(BudgetForecast.dollars($0))" })
        case .budget:
            // The open card says "then" between its steps.
            if case let .budget(next) = step, open { return StepWords(title: budgets.budget(next)?.name ?? next) }
            return StepWords(title: content.stepTitle(step, budgets: budgets))
        }
    }

    private var forecast: BudgetForecast {
        content.budgetForecast(budgets: budgets)
    }

    // MARK: Editing

    private func startEditing() {
        name = budget.name
        short = budget.short ?? ""
        note = budget.note ?? ""
        adding = false
        editing = true
    }

    private func finishEditing() {
        guard editing else { return }
        commitNames()
        commitNote()
        editing = false
        focus = nil
        adding = false
    }

    /// Return in a name. It saves by itself too: keys typed faster than the card is drawn end the
    /// typing before SwiftUI ever said the field had the keyboard.
    private func finishNaming() {
        focus = nil
        commitNames()
    }

    /// Saves the name and short name once, when editing them ends, so typing is one undo step.
    private func commitNames() {
        guard editing else { return }
        // A cleared name goes back to the saved one rather than leaving the field empty.
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = budget.name }
        let (id, name, short) = (budget.id, name, short)
        guard name != budget.name || short != (budget.short ?? "") else { return }
        edit { $0.renaming(id, name: name, short: short) }
    }

    /// Saves the note once, when typing in it ends, so a note is one undo step.
    private func commitNote() {
        guard editing else { return }
        let (id, note) = (budget.id, note)
        guard [budget].settingNote(note, in: id) != [budget] else { return }
        edit { $0.settingNote(note, in: id) }
    }
}

extension MenuContent {
    /// The account's short name, or its id when no account has it.
    func accountName(_ id: String) -> String {
        accounts.first { $0.id.rawValue == id }?.shortName ?? id
    }

    /// The source's name, or its id when no source has it.
    func sourceName(_ id: String) -> String {
        sources.first { $0.id == id }?.displayName ?? id
    }

    /// A budget step as its card names it: "Main, Spare", "OpenRouter", "then Codex".
    func stepTitle(_ step: Config.Budget.Step, budgets: [Config.Budget]) -> String {
        switch step {
        case let .accounts(ids): ids.isEmpty ? "No accounts yet" : ids.map(accountName).joined(separator: ", ")
        case let .credits(source): sourceName(source)
        case let .budget(other): "then \(budgets.budget(other)?.name ?? other)"
        }
    }

    /// The words for budgets' forecasts, from this content's outlooks, credits and names.
    func budgetForecast(budgets: [Config.Budget]) -> BudgetForecast {
        var names: [String: String] = [:]
        for account in accounts { names[account.id.rawValue] = account.shortName }
        for source in sources { names[source.id] = source.displayName }
        for budget in budgets { names[budget.id] = budget.name }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = timeZone
        return BudgetForecast(
            outlooks: outlooks,
            credits: Dictionary(credits.compactMap { snapshot in snapshot.remainingDollars.map { (snapshot.sourceID, $0) } }, uniquingKeysWith: { first, _ in first }),
            names: names,
            now: now,
            calendar: calendar
        )
    }
}

/// Keeps the open card readable, and only then follows the zoom the canvas rests at.
private struct ReadableWhenOpen: ViewModifier {
    let open: Bool
    @Environment(StudioDrags.self) private var drags: StudioDrags?

    func body(content: Content) -> some View {
        content.readable(at: open ? drags?.camera.restingZoom ?? 1 : 1)
    }
}
