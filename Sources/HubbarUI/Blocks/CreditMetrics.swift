import Foundation
import HubbarCore
import SwiftUI

extension MetricInfo {
    static let credit: [MetricInfo] = [
        .name(CreditSnapshot.self, "The credit account's name."),

        // An account that is billed afterwards has no balance, so it reads what it spent.
        MetricInfo(.balance, "Balance", "The prepaid balance that is left, and how long it lasts.", symbol: "creditcard", shapes: [.share, .series], look: .bar, bar: .icon) { (credit: CreditSnapshot, ask) in
            guard let remaining = credit.remainingDollars else { return [spent(credit, title: credit.name, ask)] }
            let caption: String? = if let days = credit.runwayDays, let burn = credit.dailyBurnRate {
                "\(Int(days.rounded())) days at \(money(burn)) a day"
            } else {
                credit.spentTodayDollars > 0 ? "\(money(credit.spentTodayDollars)) today" : nil
            }
            let share = credit.totalPurchasedDollars.flatMap { $0 > 0 ? Graph.share(remaining / $0, color: credit.tone.fill) : nil } ?? Graph()
            return [Reading(title: credit.name, value: money(remaining), unit: "left", caption: caption, tone: credit.tone, help: "\(credit.name): \(money(remaining)) credits remaining.", graph: share + .series(credit.series(ask.content)))]
        },

        MetricInfo(.runway, "Runway", "How many days the balance lasts at the recent rate.", symbol: "hourglass", bar: .icon) { (credit: CreditSnapshot, _) in
            guard let days = credit.runwayDays else { return [] }
            return [Reading(title: "\(credit.name) Runway", value: "\(Int(days.rounded()))d", unit: "left", caption: credit.dailyBurnRate.map { "at \(money($0)) a day" }, tone: credit.tone, help: "How many days \(credit.name) lasts at its recent rate.", row: Int(days.rounded()) == 1 ? "1 day" : "\(Int(days.rounded())) days")]
        },

        MetricInfo(.spend, "Spend", "What the last 30 days cost.", symbol: "dollarsign.circle", shapes: [.amounts], look: .line, bar: .icon) { (credit: CreditSnapshot, ask) in
            [spent(credit, title: "\(credit.name) Spend", ask)]
        },

        MetricInfo(.burn, "Burn", "What each day costs, against the recent rate.", symbol: "flame", shapes: [.series], look: .columns, bar: .icon) { (credit: CreditSnapshot, ask) in
            var series = credit.series(ask.content, last: 14)
            series.average = credit.dailyBurnRate
            return [Reading(
                title: "\(credit.name) Burn", value: money(credit.dailyBurnRate ?? credit.spentTodayDollars), unit: "a day", barUnit: "/d", caption: "\(money(credit.spentTodayDollars)) today", tone: credit.tone,
                help: "Recent weighted daily burn on \(credit.name).", graph: series.values.isEmpty ? Graph() : .series(series)
            )]
        },

        MetricInfo(.breakdown, "Breakdown", "The spend split by API key, model, or task.", symbol: "chart.pie", shapes: [.parts], look: .list, bar: .icon, showsNumber: false) { (credit: CreditSnapshot, _) in
            guard let top = credit.breakdown.first else { return [] }
            let total = max(credit.breakdown.reduce(0) { $0 + $1.dollars }, 1e-6)
            let parts = credit.breakdown.enumerated().map { SegmentBar.Segment(id: $1.label, value: $1.dollars / total * 100, color: Palette.series($0), amount: money($1.dollars)) }
            return [Reading(title: "\(credit.name) Breakdown", value: top.label, unit: money(top.dollars), help: "What \(credit.name) was spent on.", graph: .parts(parts), parts: parts)]
        },
    ]

    private static func spent(_ credit: CreditSnapshot, title: String, _ ask: Ask) -> Reading {
        let amount = money(credit.spent30dDollars)
        return Reading(
            title: title, value: amount, unit: "in 30 days", caption: credit.spentTodayDollars > 0 ? "\(money(credit.spentTodayDollars)) today" : nil,
            help: "\(credit.name): \(amount) spent over the last 30 days.", row: "\(amount) in 30 days", graph: .amounts(credit.series(ask.content))
        )
    }

    private static func money(_ value: Double) -> String {
        String(format: value >= 100 ? "$%.0f" : "$%.2f", value)
    }
}

private extension CreditSnapshot {
    /// By how long the balance lasts.
    var tone: Reading.Tone {
        guard let days = runwayDays else { return .plain }
        return days < 5 ? .out : days < 14 ? .tight : .plain
    }

    func series(_ content: MenuContent, last count: Int = 30) -> Series {
        let days = dailySpend.suffix(count)
        return Series(values: days.map(\.dollars), color: tone.fill, points: days.map { day in
            .init(title: content.date(day.start), value: String(format: "$%.2f", day.dollars))
        })
    }
}
