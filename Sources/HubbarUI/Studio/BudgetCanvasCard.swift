import HubbarCore
import SwiftUI

/// One budget on the studio canvas: its steps in order, each with what the forecast says. Selected,
/// the same card opens in place into the budget's editor, so the stack is changed where it is seen.
struct BudgetCanvasCard: View {
    static let closedWidth: CGFloat = 280
    static let openWidth: CGFloat = 400

    let budget: Config.Budget
    /// Every budget, which each edit returns changed.
    let budgets: [Config.Budget]
    let content: MenuContent
    let open: Bool
    let portY: CGFloat
    let onSelect: () -> Void
    /// Saves an edit as one undo step. The edit is applied to the budgets as the studio holds them
    /// when it lands, so a late edit never writes back a budget that went meanwhile.
    let edit: (@escaping ([Config.Budget]) -> [Config.Budget]) -> Void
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
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if open { editor } else { summary }
        }
        .frame(width: open ? Self.openWidth : Self.closedWidth, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(open ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: open ? 1.5 : 1))
        .background(shape.stroke(Color.accentColor.opacity(open ? 0.16 : 0), lineWidth: 6))
        .compositingGroup()
        .shadow(color: .black.opacity(open ? 0.18 : 0.07), radius: open ? 24 : 8, y: open ? 12 : 4)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.used).offset(x: -5, y: portY - 5)
        }
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.tight, wire: wire).offset(x: 5, y: portY - 5)
        }
        .wireTarget(wire)
        .contentShape(shape)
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

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            ForEach(Array(budget.steps.enumerated()), id: \.offset) { index, step in
                stepLine(index: index, step: step)
            }
        }
        .padding(14)
    }

    private var header: some View {
        HStack(spacing: 6) {
            badge
            Text(budget.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let activeAlert { AlertBadge(alert: activeAlert) }
            Spacer(minLength: 6)
            Text(budget.usedTogether ? "Used together" : "Used in order")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var badge: some View {
        Text(budget.short.flatMap { $0.isEmpty ? nil : String($0.prefix(3)) } ?? Pool.initials(budget.name))
            .font(.caption.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Palette.used.opacity(0.15), in: Capsule())
            .foregroundStyle(Palette.used)
    }

    private func stepLine(index: Int, step: Config.Budget.Step) -> some View {
        let words = words(for: index, step: step)
        return HStack(spacing: 8) {
            number(index)
            Text(words.title)
                .font(.callout.weight(.medium))
                .lineLimit(1)
            if let detail = words.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let value = words.value {
                Text(verbatim: value)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(words.warn ? Palette.out : .primary)
            }
        }
    }

    private func number(_ index: Int) -> some View {
        Text("\(index + 1)")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 18, height: 18)
            .background(Color.primary.opacity(0.07), in: Circle())
    }

    // MARK: Open

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.headline)
                    .accessibilityIdentifier("budget-name")
                    .focused($focus, equals: .name)
                    .onSubmit { focus = nil }
                TextField("Short", text: $short)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 64)
                    .focused($focus, equals: .short)
                    .onSubmit { focus = nil }
                    .help("One to three letters for the menu bar")
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 4)
            HStack(spacing: 6) {
                Text(budget.usedTogether ? "Used together" : "Used in order")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let activeAlert { AlertBadge(alert: activeAlert) }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            tabs
            switch tab {
            case .stack: stack
            case .forecast: BudgetForecastPane(budget: budget, budgets: budgets, content: content)
            case .alerts: alertPane
            case .notes: notePane
            }
            Divider()
            footer
        }
    }

    private var tabs: some View {
        HStack(spacing: 16) {
            tabButton("Stack", .stack)
            tabButton("Forecast", .forecast)
            tabButton("Alerts", .alerts)
            tabButton("Notes", .notes)
            Spacer()
        }
        .padding(.horizontal, 14)
        .overlay(alignment: .bottom) { Divider() }
        .padding(.bottom, 10)
    }

    private func tabButton(_ title: String, _ value: Tab) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { tab = value }
        } label: {
            Text(title)
                .font(.callout.weight(tab == value ? .semibold : .regular))
                .foregroundStyle(tab == value ? .primary : .secondary)
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(tab == value ? Color.primary : .clear).frame(height: 2)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(budget.steps.enumerated()), id: \.offset) { index, step in
                    if index > 0 { handOver }
                    stepEditor(index: index, step: step)
                        .findable("step:\(index)")
                }
            }
            .padding(.horizontal, 10)

            HStack(spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { adding.toggle() }
                } label: {
                    Label("Add to the stack", systemImage: adding ? "chevron.down" : "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                Spacer()
                if budget.accountIDs.count > 1 {
                    Picker("Use", selection: Binding(
                        get: { budget.usedTogether },
                        set: { together in edit { together ? $0.usingTogether(budget.id) : $0.usingInOrder(budget.id) } }
                    )) {
                        Text("In order").tag(false)
                        Text("Together").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                }
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if adding { addList.transition(.opacity) }

            Divider()
            Text(forecast.sentence(for: budget))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
    }

    /// The budget's alert: whether it is on, how likely running out has to be, and whether it is
    /// on alert now.
    private var alertPane: some View {
        let alert = budget.shownAlert
        let chances: [Double] = [0.2, 0.5, 0.8]
        return VStack(alignment: .leading, spacing: 10) {
            Toggle("Tell me when it may run out before the reset", isOn: Binding(
                get: { alert.enabled },
                set: { on in edit { $0.settingAlert(Config.Budget.Alert(enabled: on, chance: alert.chance), in: budget.id) } }
            ))
            .toggleStyle(.switch)
            .accessibilityIdentifier("alert-switch")
            .font(.callout)
            Picker("How likely", selection: Binding(
                get: { alert.chance },
                set: { chance in edit { $0.settingAlert(Config.Budget.Alert(enabled: alert.enabled, chance: chance), in: budget.id) } }
            )) {
                Text("Any real chance (20%)").tag(0.2)
                Text("Likely (50%)").tag(0.5)
                Text("Very likely (80%)").tag(0.8)
                if !chances.contains(alert.chance) {
                    Text("\(Int((alert.chance * 100).rounded()))%").tag(alert.chance)
                }
            }
            .disabled(!alert.enabled)
            .font(.callout)
            if let activeAlert {
                Label(activeAlert.detail, systemImage: "bell.badge.fill")
                    .font(.callout)
                    .foregroundStyle(Palette.tight)
            } else {
                Text(alert.enabled ? "Not on alert now." : "Off. Nothing tells you when it runs low.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text("hubbar tells you once with a notification, and again only after the forecast clears.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    /// The budget's note, typed in place and saved when typing ends.
    private var notePane: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The hidden copy of the text sizes the editor, which grows with the note rather than
            // scrolling: the canvas takes every scroll to pan.
            Text(note + "\n")
                .font(.callout)
                .padding(.horizontal, 5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
                .hidden()
                .overlay {
                    TextEditor(text: $note)
                        .font(.callout)
                        .scrollContentBackground(.hidden)
                        .scrollDisabled(true)
                        .focused($focus, equals: .note)
                        .accessibilityIdentifier("budget-note")
                }
                .padding(6)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
            Text("Anything worth keeping with this budget: what it is for, who shares it, when it renews.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var footer: some View {
            HStack {
                Toggle("Local logs", isOn: Binding(
                    get: { budget.localLogs ?? false },
                    set: { on in edit { $0.settingLocalLogs(on, in: budget.id) } }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("This Mac's Claude Code and Codex logs are this budget's history")
                Spacer()
                Button(role: .destructive) {
                    // Drafts are dropped first, so nothing writes the budget back once it went.
                    editing = false
                    focus = nil
                    edit { $0.deletingBudget(budget.id) }
                } label: {
                    Label("Delete budget", systemImage: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.out)
                .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
    }

    private var handOver: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1.5, height: 16)
            Text("when it runs out").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.leading, 18)
    }

    private func stepEditor(index: Int, step: Config.Budget.Step) -> some View {
        let words = words(for: index, step: step)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                number(index)
                Text(words.title).font(.callout.weight(.semibold)).lineLimit(1)
                if let detail = words.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let value = words.value {
                    Text(verbatim: value)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(words.warn ? Palette.out : .primary)
                }
                if step.isAccounts {
                    iconButton("chevron.up", help: "Use earlier", enabled: canMove(index, by: -1)) {
                        edit { $0.movingStep(index, by: -1, in: budget.id) }
                    }
                    iconButton("chevron.down", help: "Use later", enabled: canMove(index, by: 1)) {
                        edit { $0.movingStep(index, by: 1, in: budget.id) }
                    }
                }
                iconButton("xmark", help: "Remove this step", enabled: true) {
                    edit { $0.removingStep(index, from: budget.id) }
                }
            }
            if case let .accounts(ids) = step, ids.count > 1 || budget.usedTogether {
                HStack(spacing: 6) {
                    ForEach(ids, id: \.self) { id in
                        chip(id, step: index)
                    }
                }
                .padding(.leading, 26)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: step.isAccounts ? [] : [4, 3])))
    }

    private func chip(_ account: String, step: Int) -> some View {
        HStack(spacing: 4) {
            Text(content.accountName(account)).font(.caption)
            Button {
                edit { $0.removingAccount(account, fromStep: step, in: budget.id) }
            } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Take \(content.accountName(account)) out of this step")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func iconButton(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .help(help)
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
        return VStack(alignment: .leading, spacing: 2) {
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
                Text("Nothing more can join this budget.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func addSection(_ title: String, _ rows: [AddRow], change: @escaping (String) -> ([Config.Budget]) -> [Config.Budget]) -> some View {
        if !rows.isEmpty {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            ForEach(rows, id: \.id) { row in
                Button {
                    adding = false
                    edit(change(row.id))
                } label: {
                    HStack(spacing: 6) {
                        Label(row.name, systemImage: row.symbol)
                        if let detail = row.detail {
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("add:\(row.id)")
                .font(.callout)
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
        var warn = false
    }

    private func words(for index: Int, step: Config.Budget.Step) -> StepWords {
        switch step {
        case .accounts:
            let pool = content.pools.first { $0.id == Pool.stepID(budget: budget.id, index: index) }
            let title = content.stepTitle(step, budgets: budgets)
            let answer = pool.map { content.answer($0) }
            let out = pool.flatMap { content.outlooks[$0.id]?.runsOutAt } != nil
            return StepWords(title: title, value: answer, warn: out)
        case .credits:
            let cost = forecast.cost(ofStep: index, in: budget)
            return StepWords(title: content.stepTitle(step, budgets: budgets), detail: "pay as you go", value: cost.map { "about \(BudgetForecast.dollars($0))" })
        case .budget:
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
