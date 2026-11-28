import Charts
import HubbarCore
import SwiftUI

/// Today's use so far against what a usual day has used by this hour. The graph runs from
/// midnight to midnight: the soft area is a usual day adding up, the line is today, and the dashed
/// mark is now. A share of the pool once that is known, dollars at list price before.
@MainActor
enum TodayBlock {
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        guard let stats = content.stats[pool.id] else { return nil }
        let amount = { (dollars: Double) in stats.percent(dollars)?.share ?? dollars.dollars }
        let tone: Reading.Tone = stats.usualToday.map { usual in stats.spentToday > usual * 2 && stats.spentToday - usual > 1 ? .tight : .plain } ?? .plain
        return Reading(
            title: "Today", value: amount(stats.spentToday),
            caption: stats.usualToday.map { "usual by now \(amount($0))" },
            tone: tone,
            help: "Today's use so far, against what a usual day has used by this hour. The soft area is a usual day adding up, the line is today."
        )
    }

    /// Today against usual by now, as a bar and a tick.
    static func mark(_ pool: Pool, _ content: MenuContent) -> some View {
        let stats = content.stats[pool.id]
        let today = stats?.spentToday ?? 0
        let usual = stats?.usualToday
        let top = max(today, usual ?? 0, 0.01) * 1.25
        return Meter(value: today / top, tick: usual.map { $0 / top }, color: (reading(pool, content)?.tone ?? .plain).fill, height: 5)
            .frame(width: 24)
    }

    struct Graph: View {
        let pool: Pool
        let content: MenuContent
        let wide: Bool
        @Environment(\.calendar) private var calendar

        var body: some View {
            if let stats = content.stats[pool.id] {
                let scale = stats.dollarsPerPercent ?? 1
                Chart {
                    ForEach(Self.running(stats.usualHours, scale), id: \.hour) { point in
                        AreaMark(x: .value("Hour", point.hour), y: .value("Usual", point.total))
                            .foregroundStyle(LinearGradient(colors: [Palette.used.opacity(0.30), Palette.used.opacity(0.06)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                    }
                    ForEach(Self.running(stats.todayHours, scale), id: \.hour) { point in
                        LineMark(x: .value("Hour", point.hour), y: .value("Today", point.total))
                            .foregroundStyle(Palette.used)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .interpolationMethod(.monotone)
                    }
                    RuleMark(x: .value("Now", Self.hour(of: content.now, calendar)))
                        .foregroundStyle(Color.primary.opacity(0.3))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                .chartXScale(domain: 0 ... 24)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: wide ? 56 : 30)
                .smoothly(value: stats.todayHours)
                .accessibilityHidden(true)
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
