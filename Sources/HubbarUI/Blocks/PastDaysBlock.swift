import Charts
import HubbarCore
import SwiftUI

/// What each of the last days used, today last and solid, with the usual day as a dashed line.
/// Pointing at a day puts its value in the header. A share of the pool once that is known,
/// dollars at list price before. Compact shows only the average; regular a week; wide two.
struct PastDaysBlock: View {
    let block: Block
    let content: MenuContent
    @State private var selected: Date?

    var body: some View {
        if let pool = content.pool(block.subject), let stats = content.stats[pool.id], !stats.pastDays.isEmpty {
            let days = Array(stats.pastDays.suffix(block.width == .wide ? 14 : 7))
            let amounts = days.map { stats.percent($0.dollars) ?? $0.dollars }
            let average = amounts.dropLast().reduce(0, +) / Double(max(1, amounts.count - 1))
            let picked = selected.flatMap { day in days.firstIndex { Calendar.current.isDate($0.start, inSameDayAs: day) } }
            VStack(alignment: .leading, spacing: 6) {
                BlockHeader(
                    title: picked.map { days[$0].start.formatted(.dateTime.weekday(.wide).day()) } ?? "Past \(days.count) days",
                    value: Text(verbatim: Self.label(picked.map { amounts[$0] } ?? average, stats) + (picked == nil ? " a day" : "")),
                    help: "What each day used, today last. The dashed line is the average day. Point at a day to read it."
                )
                if block.width != .compact {
                    Chart {
                        ForEach(Array(days.enumerated()), id: \.element.start) { index, day in
                            BarMark(x: .value("Day", day.start, unit: .day), y: .value("Used", amounts[index]))
                                .foregroundStyle(index == days.count - 1 || index == picked ? Palette.used : Palette.used.opacity(0.4))
                                .clipShape(RoundedRectangle(cornerRadius: 2))
                        }
                        RuleMark(y: .value("Average", average))
                            .foregroundStyle(Color.primary.opacity(0.4))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    .chartXSelection(value: $selected)
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                        }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: block.width == .wide ? 70 : 54)
                    .smoothly(value: amounts)
                    .accessibilityLabel("Past \(days.count) days, \(Self.label(average, stats)) a day on average")
                }
            }
        }
    }

    private static func label(_ value: Double, _ stats: PoolStats) -> String {
        stats.dollarsPerPercent == nil ? value.dollars : value.share
    }
}
