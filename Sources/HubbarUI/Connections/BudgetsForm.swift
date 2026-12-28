import HubbarCore
import SwiftUI

/// Which accounts count together, under what name, and what takes over when they run out.
struct BudgetsForm: View {
    let model: ConnectionsModel

    var body: some View {
        let shown = model.budgets
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Budgets").font(Scale.compact).accessibilityAddTraits(.isHeader)
                Spacer()
                if model.canUndoBudgets { Button("Undo last") { model.undoBudgets() }.controlSize(.small) }
            }
            Text("Accounts in one budget count together. When one step runs out, the next takes over.").font(Scale.small).foregroundStyle(Palette.caption).fixedSize(horizontal: false, vertical: true)
            if let trouble = model.budgetTrouble { Text(verbatim: trouble).foregroundStyle(Palette.out).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            ForEach(Array(shown.budgets.enumerated()), id: \.element.id) { index, budget in BudgetCard(budget: budget, place: index, shown: shown, model: model) }
            if !shown.alone.isEmpty {
                Text("On their own").font(Scale.small).foregroundStyle(Palette.caption)
                ForEach(shown.alone) { account in
                    HStack {
                        Text(verbatim: account.name).lineLimit(1).truncationMode(.middle).help(account.name)
                        Spacer(minLength: Scale.gap)
                        Button("Make a budget") { model.changeBudgets { $0 + [Config.Budget(id: account.id, name: account.name, steps: [.accounts([account.id])])] } }
                            .controlSize(.small).accessibilityLabel(Text(verbatim: "Make a budget of \(account.name)"))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("budgets")
    }
}

private struct BudgetCard: View {
    let budget: Config.Budget
    let place: Int
    let shown: BudgetsShown
    let model: ConnectionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Scale.gap) {
                Typed("Name", budget.name) { name in model.changeBudgets { $0.renaming(budget.id, name: name, short: budget.short) } }
                Typed("Short name", budget.short ?? "", prompt: "Short") { short in model.changeBudgets { $0.renaming(budget.id, name: budget.name, short: short) } }.frame(width: 58)
                more
            }
            ForEach(Array(budget.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: Scale.gap) {
                    Text(verbatim: "\(index + 1)").font(Scale.small.monospacedDigit()).foregroundStyle(Palette.caption).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        switch step {
                        case let .accounts(ids): ForEach(ids, id: \.self) { id in line(name(id, in: shown.accounts)) { model.changeBudgets { $0.removingAccount(id, fromStep: index, in: budget.id) } } }
                        case let .credits(id): line("Credits: " + name(id, in: shown.credits)) { model.changeBudgets { $0.removingStep(index, from: budget.id) } }
                        case let .budget(id): line("Then " + (shown.budgets.budget(id)?.name ?? id)) { model.changeBudgets { $0.removingStep(index, from: budget.id) } }
                        }
                    }
                }
            }
            warning
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: budget.name))
    }

    private func name(_ id: String, in choices: [BudgetsShown.Choice]) -> String { choices.first { $0.id == id }?.name ?? "\(id) (not there now)" }

    private func line(_ words: String, remove: @escaping () -> Void) -> some View {
        HStack {
            Text(verbatim: words).lineLimit(1).truncationMode(.middle).help(words)
            Spacer(minLength: 4)
            Button(action: remove) { Image(systemName: "minus.circle").contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(Palette.caption).help("Take it out").accessibilityLabel(Text(verbatim: "Take out \(words)"))
        }
    }

    private var more: some View {
        let additions = shown.budgets.additions(to: budget.id, accounts: shown.accounts.map(\.id), creditSources: shown.credits.map(\.id))
        return Menu {
            if !additions.accounts.isEmpty { Menu("Add an account") { ForEach(additions.accounts, id: \.self) { id in Button(name(id, in: shown.accounts)) { model.changeBudgets { $0.addingAccounts([id], to: budget.id) } } } } }
            if !additions.credits.isEmpty { Menu("End with credits") { ForEach(additions.credits, id: \.self) { id in Button(name(id, in: shown.credits)) { model.changeBudgets { $0.addingCredits(id, to: budget.id) } } } } }
            if !additions.budgets.isEmpty { Menu("Hand over to") { ForEach(additions.budgets, id: \.self) { id in Button(shown.budgets.budget(id)?.name ?? id) { model.changeBudgets { $0.addingBudget(id, to: budget.id) } } } } }
            if budget.accountIDs.count > 1 {
                if budget.usedTogether { Button("Use accounts one after another") { model.changeBudgets { $0.usingInOrder(budget.id) } } } else { Button("Use accounts together") { model.changeBudgets { $0.usingTogether(budget.id) } } }
            }
            Divider()
            Button("Move up") { model.changeBudgets { $0.moved(place, by: -1) } }.disabled(place == 0)
            Button("Move down") { model.changeBudgets { $0.moved(place, by: 1) } }.disabled(place == shown.budgets.count - 1)
            Divider()
            Button("Split up", role: .destructive) { model.changeBudgets { $0.deletingBudget(budget.id) } }
        } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Change what is in it").accessibilityLabel(Text(verbatim: "Change \(budget.name)"))
    }

    private var warning: some View {
        let alert = budget.shownAlert
        return HStack(spacing: Scale.line) {
            Text("Warn me").font(Scale.small).foregroundStyle(Palette.caption)
            Picker("", selection: Binding { alert.enabled ? Int((alert.chance * 100).rounded()) : 0 } set: { percent in
                model.changeBudgets { $0.settingAlert(.init(enabled: percent > 0, chance: percent > 0 ? Double(percent) / 100 : alert.chance), in: budget.id) }
            }) {
                Text("never").tag(0)
                ForEach(Set([25, 50, 75, 90] + (alert.enabled ? [Int((alert.chance * 100).rounded())] : [])).sorted(), id: \.self) { Text(verbatim: "when running out is \($0)% likely").tag($0) }
            }
            .labelsHidden().controlSize(.small).accessibilityLabel("Warn me")
        }
    }
}

/// A text that is taken over when someone is done with it, and not at every letter.
private struct Typed: View {
    let label: String
    let value: String
    let prompt: String
    let done: (String) -> Void
    @State private var text: String
    @FocusState private var isTyping: Bool

    init(_ label: String, _ value: String, prompt: String = "", done: @escaping (String) -> Void) {
        (self.label, self.value, self.prompt, self.done) = (label, value, prompt, done)
        _text = State(initialValue: value)
    }

    var body: some View {
        TextField(prompt, text: $text).textFieldStyle(.roundedBorder).focused($isTyping).accessibilityLabel(Text(verbatim: label))
            .onSubmit(finish)
            .onChange(of: isTyping) { if !isTyping { finish() } }
            .onChange(of: value) { text = value }
    }

    private func finish() {
        if text != value { done(text) }
        // What was not taken over, such as an empty name, does not stay.
        text = value
    }
}

private extension Array {
    func moved(_ index: Int, by offset: Int) -> [Element] {
        var list = self
        guard indices.contains(index), indices.contains(index + offset) else { return self }
        list.swapAt(index, index + offset)
        return list
    }
}
