import HubbarCore
import SwiftUI

/// The days left in the pool's window, one column each: what a usual day takes from the pool,
/// with today's use so far filled in.
struct DaysBlock: View {
    let block: Block
    let content: MenuContent
    @Environment(\.calendar) private var calendar

    var body: some View {
        if let pool = content.pool(block.subject), let outlook = content.outlooks[pool.id], !outlook.days.isEmpty {
            let days = outlook.days.prefix(8)
            let tallest = max(1, days.enumerated().map { $0.element.usualPercent + ($0.offset == 0 ? outlook.usedToday : 0) }.max() ?? 1)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(days.enumerated()), id: \.element.start) { index, day in
                    let used = index == 0 && calendar.isDate(day.start, inSameDayAs: content.now) ? outlook.usedToday : 0
                    VStack(spacing: 4) {
                        Text((used + day.usualPercent).percent)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        VStack(spacing: 0) {
                            Rectangle().fill(Color.accentColor.opacity(0.35))
                                .frame(height: 44 * day.usualPercent / tallest)
                            Rectangle().fill(Color.accentColor)
                                .frame(height: 44 * used / tallest)
                        }
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        Text(day.start, format: .dateTime.weekday(.narrow))
                            .font(.caption2)
                            .foregroundStyle(index == 0 ? .primary : .secondary)
                    }
                }
            }
            .frame(height: 76, alignment: .bottom)
            .accessibilityElement(children: .combine)
        }
    }
}
