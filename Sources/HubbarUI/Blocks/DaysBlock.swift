import Charts
import HubbarCore
import SwiftUI

/// The days left in the pool's window, one bar each: the faint part is what a usual day takes,
/// today's solid part is what it has taken so far.
struct DaysBlock: View {
    let block: Block
    let content: MenuContent
    @Environment(\.calendar) private var calendar

    var body: some View {
        if let pool = content.pool(block.subject), let outlook = content.outlooks[pool.id], !outlook.days.isEmpty {
            let days = Array(outlook.days.prefix(block.width == .wide ? 14 : 8))
            let ahead = days.reduce(0) { $0 + $1.usualPercent }
            VStack(alignment: .leading, spacing: 6) {
                BlockHeader(
                    title: "Days ahead",
                    value: Text(verbatim: "\(ahead.share) more"),
                    help: "What your usual days would still use before the window resets, day by day. Today's solid part is what it has used so far."
                )
                if block.width != .compact {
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
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                        }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: block.width == .wide ? 70 : 54)
                    .smoothly(value: days.map(\.usualPercent))
                    .accessibilityLabel("Usual days would use \(ahead.share) more before the reset")
                }
            }
        }
    }
}
