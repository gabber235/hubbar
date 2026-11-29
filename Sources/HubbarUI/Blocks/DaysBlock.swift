import Charts
import HubbarCore
import SwiftUI

/// The days left in the pool's window, one bar each: the soft part is what a usual day takes,
/// today's solid part is what it has taken so far.
struct DaysBlock: View {
    let block: Block
    let content: MenuContent
    @Environment(\.calendar) private var calendar

    var body: some View {
        if let pool = content.pool(block.subject), let outlook = content.outlooks[pool.id], let reading = Self.reading(pool, content) {
            let days = Array(outlook.days.prefix(Self.count(block)))
            let wide = block.width == .wide
            let look = block.look(on: .menu)
            StatView(reading: reading, width: block.width) {
                if look == .line {
                    FigureView(figure: .series(days.map(\.usualPercent), color: Palette.usual), look: .line, height: wide ? 50 : 28)
                } else if look == .columns {
                Chart {
                    ForEach(Array(days.enumerated()), id: \.element.start) { index, day in
                        if index == 0, calendar.isDate(day.start, inSameDayAs: content.now) {
                            BarMark(x: .value("Day", day.start, unit: .day), y: .value("Share", outlook.usedToday))
                                .foregroundStyle(Palette.used)
                        }
                        BarMark(x: .value("Day", day.start, unit: .day), y: .value("Share", day.usualPercent))
                            .foregroundStyle(Palette.usual)
                    }
                }
                .chartXAxis {
                    if wide {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                                .font(.caption2)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: wide ? 60 : 28)
                .smoothly(value: days.map(\.usualPercent))
                }
            }
        }
    }

    /// How many days ahead the block shows.
    static func count(_ block: Block) -> Int {
        block.choice(.days, on: .menu).flatMap { Int($0) } ?? 7
    }

    @MainActor
    static func figure(_ pool: Pool, _ content: MenuContent) -> Figure? {
        guard let outlook = content.outlooks[pool.id], !outlook.days.isEmpty else { return nil }
        return .series(outlook.days.prefix(7).map(\.usualPercent), color: Palette.usual)
    }

    @MainActor
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        guard let outlook = content.outlooks[pool.id], !outlook.days.isEmpty else { return nil }
        let ahead = outlook.days.reduce(0) { $0 + $1.usualPercent }
        return Reading(
            title: "Days ahead", value: ahead.share, unit: "to come",
            help: "What your usual days would still use before the window resets, day by day. Today's solid part is what it has used so far."
        )
    }
}
