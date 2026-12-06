import HubbarCore
import SwiftUI

/// Lists all cloud credit providers with remaining balance, today's burn, and runway days.
struct CreditsBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListTitle(text: "Cloud Credits")
            ForEach(content.credits) { credit in
                CreditRow(credit: credit)
                    .modifier(HoverHighlight())
                    .hoverPopUp(for: .creditAccount(credit.sourceID), content: content, panelID: block.options["hoverPanel"])
            }
        }
    }
}

private struct CreditRow: View {
    let credit: CreditSnapshot

    var body: some View {
        let tone = CreditBalanceBlock.tone(credit)
        HStack(spacing: 8) {
            Circle().fill(tone.fill).frame(width: 6, height: 6)
            Text(credit.name).font(.callout.weight(.medium)).lineLimit(1)
            Spacer(minLength: 6)
            if let remaining = credit.remainingDollars {
                Text(verbatim: CreditBalanceBlock.formatMoney(remaining))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(tone == .plain ? Color.primary : tone.text)
            } else {
                Text(verbatim: "\(CreditBalanceBlock.formatMoney(credit.spent30dDollars)) / 30d")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let days = credit.runwayDays {
                Text(verbatim: "\(Int(days.rounded()))d")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(tone == .plain ? Color.secondary : tone.text)
                    .frame(width: 34, alignment: .trailing)
            }
        }
    }
}

/// Remaining credit balance & runway forecast for one cloud provider.
@MainActor
enum CreditBalanceBlock {
    static func tone(_ credit: CreditSnapshot) -> Reading.Tone {
        guard let days = credit.runwayDays else { return .plain }
        if days < 5 { return .out }
        if days < 14 { return .tight }
        return .plain
    }

    static func formatMoney(_ value: Double) -> String {
        if value >= 100 { return String(format: "$%.0f", value) }
        return String(format: "$%.2f", value)
    }

    static func reading(_ credit: CreditSnapshot) -> Reading {
        let tone = Self.tone(credit)
        if let remaining = credit.remainingDollars {
            let caption: String? = if let days = credit.runwayDays, let burn = credit.dailyBurnRate {
                "~\(Int(days.rounded()))d left at \(formatMoney(burn))/d"
            } else if credit.spentTodayDollars > 0 {
                "\(formatMoney(credit.spentTodayDollars)) today"
            } else {
                nil
            }
            return Reading(
                title: credit.name,
                value: formatMoney(remaining),
                unit: "left",
                barUnit: nil,
                caption: caption,
                tone: tone,
                help: "\(credit.name): \(formatMoney(remaining)) credits remaining."
            )
        }
        return Reading(
            title: credit.name,
            value: formatMoney(credit.spent30dDollars),
            unit: "30d",
            barUnit: nil,
            caption: credit.spentTodayDollars > 0 ? "\(formatMoney(credit.spentTodayDollars)) today" : nil,
            tone: .plain,
            help: "\(credit.name): \(formatMoney(credit.spent30dDollars)) spent over the last 30 days."
        )
    }

    struct View: SwiftUI.View {
        let credit: CreditSnapshot
        let width: Block.Width

        var body: some SwiftUI.View {
            let reading = CreditBalanceBlock.reading(credit)
            StatView(reading: reading, width: width) {
                if let remaining = credit.remainingDollars, let total = credit.totalPurchasedDollars, total > 0 {
                    Meter(value: remaining / total, color: reading.tone.fill, height: 6)
                } else if credit.dailySpend.count >= 2 {
                    Sparkline(values: credit.dailySpend.map(\.dollars), color: reading.tone.fill)
                        .frame(height: width == .wide ? 36 : 24)
                }
            }
        }
    }
}

/// Daily burn rate & spend history chart for one cloud credit provider.
@MainActor
enum CreditBurnBlock {
    static func reading(_ credit: CreditSnapshot) -> Reading {
        let rate = credit.dailyBurnRate ?? credit.spentTodayDollars
        return Reading(
            title: "\(credit.name) Burn",
            value: CreditBalanceBlock.formatMoney(rate),
            unit: "/ day",
            barUnit: "/d",
            caption: "\(CreditBalanceBlock.formatMoney(credit.spentTodayDollars)) today",
            tone: CreditBalanceBlock.tone(credit),
            help: "Recent weighted daily burn on \(credit.name)."
        )
    }

    struct View: SwiftUI.View {
        let credit: CreditSnapshot
        let width: Block.Width

        var body: some SwiftUI.View {
            let reading = CreditBurnBlock.reading(credit)
            StatView(reading: reading, width: width) {
                if !credit.dailySpend.isEmpty {
                    Columns(values: credit.dailySpend.suffix(14).map(\.dollars), color: reading.tone.fill, average: credit.dailyBurnRate)
                        .frame(height: width == .wide ? 42 : 28)
                }
            }
        }
    }
}

/// Spend breakdown by API key, model, workspace, or task.
struct CreditBreakdownBlock: View {
    let credit: CreditSnapshot

    var body: some View {
        let total = max(credit.breakdown.reduce(0) { $0 + $1.dollars }, 1e-6)
        VStack(alignment: .leading, spacing: 6) {
            ListTitle(text: "\(credit.name) Breakdown")
            ForEach(Array(credit.breakdown.prefix(5).enumerated()), id: \.element.id) { index, item in
                let share = item.dollars / total
                HStack(spacing: 6) {
                    Text(item.label).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 116, alignment: .leading)
                    Meter(value: share, color: Palette.series(index), height: 5)
                    Text(verbatim: CreditBalanceBlock.formatMoney(item.dollars))
                        .font(.caption.monospacedDigit())
                        .frame(width: 48, alignment: .trailing)
                }
                .help("\(item.label): \(CreditBalanceBlock.formatMoney(item.dollars))")
            }
        }
    }
}
