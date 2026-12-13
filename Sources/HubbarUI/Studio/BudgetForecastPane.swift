import HubbarCore
import SwiftUI

/// The budget card's Forecast tab: the budget's outlook in a sentence, then each step that holds
/// room with its outlook bar, how likely it runs out before the reset and when, and what each
/// account leaves spare at the reset.
struct BudgetForecastPane: View {
    let budget: Config.Budget
    let budgets: [Config.Budget]
    let content: MenuContent

    var body: some View {
        let forecast = content.budgetForecast(budgets: budgets)
        VStack(alignment: .leading, spacing: 12) {
            Text(forecast.sentence(for: budget))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(content.outlookRows(for: budget, budgets: budgets, forecast: forecast), id: \.index) { row in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(row.title).font(.callout.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(verbatim: row.chance)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(row.warn ? Palette.out : .secondary)
                    }
                    if let pool = content.pools.first(where: { $0.id == Pool.stepID(budget: budget.id, index: row.index) }) {
                        PoolMeter(pool: pool, content: content)
                    }
                    ForEach(row.lines, id: \.self) { line in
                        Text(verbatim: line).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}

/// One step of a budget as the Forecast tab says it.
struct BudgetOutlookRow: Equatable {
    /// The step's place in the budget.
    var index: Int
    var title: String
    /// "12% chance to run out", or "learning" while there is no outlook.
    var chance: String
    /// When it runs out, and what is spare or spent at the reset.
    var lines: [String]
    /// Whether it runs out before the reset.
    var warn: Bool
}

extension MenuContent {
    /// The budget's steps that hold room, each with its outlook in plain words.
    func outlookRows(for budget: Config.Budget, budgets: [Config.Budget], forecast: BudgetForecast) -> [BudgetOutlookRow] {
        return budget.steps.enumerated().compactMap { index, step in
            let outlook = outlooks[Pool.stepID(budget: budget.id, index: index)]
            let title = stepTitle(step, budgets: budgets)
            var lines: [String] = []
            switch step {
            case let .accounts(ids):
                if let outlook {
                    let spare = ids.map { id in
                        "\(accountName(id)) \((outlook.spareAtReset[AccountID(rawValue: id)] ?? 0).percent)"
                    }
                    lines.append("Spare at the reset: \(spare.joined(separator: ", "))")
                }
            case .credits:
                if let cost = forecast.cost(ofStep: index, in: budget) {
                    lines.append("About \(BudgetForecast.dollars(cost)) spent before the reset")
                }
            case .budget:
                return nil
            }
            guard let outlook else {
                return BudgetOutlookRow(index: index, title: title, chance: "learning", lines: lines, warn: false)
            }
            if let out = outlook.runsOutAt { lines.insert("Runs out \(moment(out))", at: 0) }
            return BudgetOutlookRow(
                index: index, title: title,
                chance: "\((outlook.runOutChance * 100).percent) chance to run out",
                lines: lines, warn: outlook.runsOutAt != nil
            )
        }
    }
}
