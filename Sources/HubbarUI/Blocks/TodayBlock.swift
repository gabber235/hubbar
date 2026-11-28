import Charts
import HubbarCore
import SwiftUI

/// Today's use so far against what a usual day has used by this hour. The graph runs from
/// midnight to midnight: the faint area is a usual day adding up, the line is today, and the
/// mark is now. A share of the pool once that is known, dollars at list price before.
@MainActor
enum TodayBlock {
    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        guard let pool = content.pool(block.subject), let stats = content.stats[pool.id] else { return nil }
        func amount(_ dollars: Double) -> String { stats.percent(dollars)?.share ?? dollars.dollars }
        let spent = amount(stats.spentToday)
        let usual = stats.usualToday.map(amount)
        switch block.width {
        case .compact: return Text(verbatim: "\(spent) today")
        case .regular: return usual.map { Text(verbatim: "\(spent), usually \($0)") } ?? Text(verbatim: spent)
        case .wide: return usual.map { Text(verbatim: "\(spent) today, a usual day \($0) by now") } ?? Text(verbatim: "\(spent) used today")
        }
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent
        @Environment(\.calendar) private var calendar

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject), let stats = content.stats[pool.id] {
                let scale = stats.dollarsPerPercent ?? 1
                let amount = { (dollars: Double) in stats.percent(dollars)?.share ?? dollars.dollars }
                VStack(alignment: .leading, spacing: 6) {
                    BlockHeader(
                        title: "Today",
                        value: Text(verbatim: amount(stats.spentToday)),
                        detail: stats.usualToday.map { Text(verbatim: "usual \(amount($0))") },
                        help: "Today's use so far, against what a usual day has used by this hour. The faint area is a usual day adding up, the line is today."
                    )
                    if block.width != .compact {
                        Chart {
                            ForEach(Self.running(stats.usualHours, scale), id: \.hour) { point in
                                AreaMark(x: .value("Hour", point.hour), y: .value("Usual", point.total))
                                    .foregroundStyle(Palette.usual)
                                    .interpolationMethod(.monotone)
                            }
                            ForEach(Self.running(stats.todayHours, scale), id: \.hour) { point in
                                LineMark(x: .value("Hour", point.hour), y: .value("Today", point.total))
                                    .foregroundStyle(Palette.used)
                                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                                    .interpolationMethod(.monotone)
                            }
                            RuleMark(x: .value("Now", Self.hour(of: content.now, calendar)))
                                .foregroundStyle(Color.primary.opacity(0.35))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                        }
                        .chartXScale(domain: 0 ... 24)
                        .chartXAxis {
                            if block.width == .wide {
                                AxisMarks(values: [0, 6, 12, 18, 24]) { value in
                                    AxisValueLabel { Text(verbatim: "\(value.as(Int.self) ?? 0)h").font(.caption2) }
                                }
                            }
                        }
                        .chartYAxis(.hidden)
                        .frame(height: block.width == .wide ? 64 : 40)
                        .smoothly(value: stats.todayHours)
                        .accessibilityLabel(TodayBlock.text(block, content) ?? Text(verbatim: ""))
                    }
                }
            }
        }

        /// The hours added up, starting from zero at midnight.
        static func running(_ hours: [Double], _ scale: Double) -> [(hour: Double, total: Double)] {
            var total = 0.0
            return [(0, 0)] + hours.enumerated().map { index, value in
                total += value / scale
                return (Double(index + 1), total)
            }
        }

        static func hour(of date: Date, _ calendar: Calendar) -> Double {
            date.timeIntervalSince(calendar.startOfDay(for: date)) / 3600
        }
    }
}
