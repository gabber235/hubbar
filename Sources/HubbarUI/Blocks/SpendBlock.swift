import Charts
import HubbarCore
import SwiftUI

/// What the pool's use in this window would cost at list prices, with the last days' spend as a
/// small line.
@MainActor
enum SpendBlock {
    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        guard let pool = content.pool(block.subject), let stats = content.stats[pool.id] else { return nil }
        switch block.width {
        case .compact: return Text(verbatim: stats.spent.dollars)
        case .regular: return Text(verbatim: "\(stats.spent.dollars) this window")
        case .wide: return Text(verbatim: "\(stats.spent.dollars) this window, \(stats.spentToday.dollars) today")
        }
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject), let stats = content.stats[pool.id] {
                HStack(alignment: .center, spacing: 12) {
                    BlockHeader(
                        title: "Spend",
                        value: Text(verbatim: stats.spent.dollars),
                        detail: block.width == .wide ? Text(verbatim: "\(stats.spentToday.dollars) today") : nil,
                        help: "What this window's use would cost at API list prices. Subscriptions don't charge this, but it shows what your use is worth. The line is the last two weeks."
                    )
                    if block.width != .compact {
                        let days = Array(stats.pastDays.enumerated())
                        Chart(days, id: \.element.start) { index, day in
                            AreaMark(x: .value("Day", index), y: .value("Spend", day.dollars))
                                .foregroundStyle(LinearGradient(colors: [Palette.used.opacity(0.3), Palette.used.opacity(0)], startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.monotone)
                            LineMark(x: .value("Day", index), y: .value("Spend", day.dollars))
                                .foregroundStyle(Palette.used)
                                .lineStyle(StrokeStyle(lineWidth: 1.5))
                                .interpolationMethod(.monotone)
                        }
                        .chartXAxis(.hidden)
                        .chartYAxis(.hidden)
                        .frame(width: 84, height: 22)
                        .accessibilityHidden(true)
                    }
                }
            }
        }
    }
}
