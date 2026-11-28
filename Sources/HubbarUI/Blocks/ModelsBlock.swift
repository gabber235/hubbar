import HubbarCore
import SwiftUI

/// Which models this window's use went to: one bar split by model, with a legend. Compact shows
/// the top model only; regular the top three in the legend; wide every model.
struct ModelsBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let shares = Self.shares(block, content), let top = shares.first {
            VStack(alignment: .leading, spacing: 7) {
                BlockHeader(
                    title: "Models",
                    value: Text(verbatim: "\(top.model) \(top.part.percent)"),
                    help: "Which models this window's use went to, by list price. Heavier models take more of the quota for the same work."
                )
                if block.width != .compact {
                    SegmentBar(segments: shares.enumerated().map { index, share in
                        .init(id: share.model, value: share.part, color: Palette.series[min(index, Palette.series.count - 1)])
                    }, height: 8)
                    HStack(spacing: 12) {
                        ForEach(Array(shares.prefix(block.width == .wide ? shares.count : 3).enumerated()), id: \.element.model) { index, share in
                            HStack(spacing: 4) {
                                Circle().fill(Palette.series[min(index, Palette.series.count - 1)]).frame(width: 6, height: 6)
                                Text(share.model).foregroundStyle(.secondary)
                                Text(share.part.percent)
                            }
                        }
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .lineLimit(1)
                }
            }
        }
    }

    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        guard let shares = shares(block, content), !shares.isEmpty else { return nil }
        let top = shares.prefix(block.width == .compact ? 1 : block.width == .regular ? 2 : 3)
        return Text(verbatim: top.map { "\($0.model) \($0.part.percent)" }.joined(separator: ", "))
    }

    /// Each model's share of the window's spend, in percent, most first.
    private static func shares(_ block: Block, _ content: MenuContent) -> [(model: String, part: Double)]? {
        guard let pool = content.pool(block.subject), let stats = content.stats[pool.id], stats.spent > 0 else { return nil }
        return stats.models.map { ($0.model, $0.dollars / stats.spent * 100) }
    }
}
