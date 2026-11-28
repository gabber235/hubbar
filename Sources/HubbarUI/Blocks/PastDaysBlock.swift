import HubbarCore
import SwiftUI

/// What each of the last days used, today last and highlighted: a share of the pool once that is
/// known, dollars at list price before. Compact shows a week, the others two.
struct PastDaysBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let pool = content.pool(block.subject), let stats = content.stats[pool.id], !stats.pastDays.isEmpty {
            let days = Array(stats.pastDays.suffix(block.width == .compact ? 7 : 14))
            let amounts = days.map { stats.percent($0.dollars) ?? $0.dollars }
            let tallest = max(amounts.max() ?? 0, 0.0001)
            let average = amounts.dropLast().reduce(0, +) / Double(max(1, amounts.count - 1))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Past \(days.count) days").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Self.label(average, stats)) a day").font(.callout).monospacedDigit()
                }
                HStack(alignment: .bottom, spacing: block.width == .compact ? 6 : 3) {
                    ForEach(Array(days.enumerated()), id: \.element.start) { index, day in
                        let isToday = index == days.count - 1
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.accentColor.opacity(isToday ? 1 : 0.45))
                                .frame(height: max(1, 40 * amounts[index] / tallest))
                            Text(day.start, format: .dateTime.weekday(.narrow))
                                .font(.caption2)
                                .foregroundStyle(isToday ? .primary : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 56, alignment: .bottom)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Past \(days.count) days, \(Self.label(average, stats)) a day on average")
        }
    }

    private static func label(_ value: Double, _ stats: PoolStats) -> String {
        stats.dollarsPerPercent == nil ? value.dollars : value.share
    }
}
