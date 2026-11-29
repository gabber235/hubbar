import Charts
import HubbarCore
import SwiftUI

/// What each of the last days used, today last and solid, with the average day as a dashed line.
/// Pointing at a day puts its value in the header. A share of the pool once that is known, dollars
/// at list price before. It shows one week or two.
struct PastDaysBlock: View {
    let block: Block
    let content: MenuContent
    @State private var selected: Date?

    var body: some View {
        let count = DaysBlock.count(block)
        if let pool = content.pool(block.subject), let stats = content.stats[pool.id], let reading = Self.reading(pool, content, days: count) {
            let days = Array(stats.pastDays.suffix(count))
            let look = block.look(on: .menu)
            let amounts = days.map { stats.percent($0.dollars) ?? $0.dollars }
            let average = Self.average(amounts)
            let picked = selected.flatMap { day in days.firstIndex { Calendar.current.isDate($0.start, inSameDayAs: day) } }
            let shown = picked.map { index in
                Reading(title: days[index].start.formatted(Date.FormatStyle(locale: content.locale, timeZone: content.timeZone).weekday(.wide)), value: Self.label(amounts[index], stats), caption: reading.caption, help: reading.help)
            } ?? reading
            StatView(reading: shown, width: block.width) {
                if look == .line {
                    FigureView(figure: .series(amounts), look: .line, height: block.width == .wide ? 44 : 28)
                } else if look == .columns {
                Chart {
                    ForEach(Array(days.enumerated()), id: \.element.start) { index, day in
                        BarMark(x: .value("Day", day.start, unit: .day), y: .value("Used", amounts[index]))
                            .foregroundStyle(index == days.count - 1 || index == picked ? Palette.used : Palette.usual)
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                    }
                    RuleMark(y: .value("Average", average))
                        .foregroundStyle(Color.primary.opacity(0.3))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                .chartXSelection(value: $selected)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: block.width == .wide ? 44 : 28)
                .smoothly(value: amounts)
                }
            }
        }
    }

    @MainActor
    static func figure(_ pool: Pool, _ content: MenuContent) -> Figure? {
        guard let stats = content.stats[pool.id], !stats.pastDays.isEmpty else { return nil }
        return .series(stats.pastDays.suffix(7).map { stats.percent($0.dollars) ?? $0.dollars })
    }

    @MainActor
    static func reading(_ pool: Pool, _ content: MenuContent, days count: Int = 7) -> Reading? {
        guard let stats = content.stats[pool.id], !stats.pastDays.isEmpty else { return nil }
        let days = Array(stats.pastDays.suffix(count))
        let amounts = days.map { stats.percent($0.dollars) ?? $0.dollars }
        return Reading(
            title: "Past \(days.count) days", value: label(average(amounts), stats), unit: "a day",
            caption: amounts.last.map { "today \(label($0, stats))" },
            help: "What each day used, today last. The dashed line is the average day. Point at a day to read it."
        )
    }

    /// The average of the whole days, leaving out today.
    private static func average(_ amounts: [Double]) -> Double {
        amounts.dropLast().reduce(0, +) / Double(max(1, amounts.count - 1))
    }

    private static func label(_ value: Double, _ stats: PoolStats) -> String {
        stats.dollarsPerPercent == nil ? value.dollars : value.share
    }
}
