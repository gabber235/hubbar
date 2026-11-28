import HubbarCore
import SwiftUI

/// How much a day can take from now on and still use the room up by the reset, against what a
/// usual day takes: the answer to "can I use more?".
@MainActor
enum PerDayBlock {
    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        guard let pool = content.pool(block.subject), let perDay = content.perDay(pool) else { return nil }
        switch block.width {
        case .compact: return Text(verbatim: "\(perDay.share)/day")
        case .regular: return Text(verbatim: "\(perDay.share) a day")
        case .wide: return content.resetsAt(pool).map { Text("can use \(perDay.share) a day until \($0.moment(from: content.now))") }
        }
    }

    /// A usual whole day, as a share of the pool.
    static func usualDay(_ pool: Pool, _ content: MenuContent) -> Double? {
        guard let stats = content.stats[pool.id], !stats.usualHours.isEmpty else { return nil }
        return stats.percent(stats.usualHours.reduce(0, +))
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject), let perDay = content.perDay(pool) {
                let usual = PerDayBlock.usualDay(pool, content)
                VStack(alignment: .leading, spacing: 7) {
                    BlockHeader(
                        title: "Per day",
                        value: Text(verbatim: perDay.share),
                        detail: usual.map { Text(verbatim: "usual \($0.share)") },
                        color: usual.map { perDay < $0 ? Palette.tight : .primary } ?? .primary,
                        help: "How much each day can use from now on and still use all the room by the reset, against what a usual day uses. More than usual means room to push."
                    )
                    if block.width != .compact, let usual {
                        let top = max(perDay, usual) * 1.15
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                            GridRow {
                                Text("can use").font(.caption2).foregroundStyle(.secondary)
                                SegmentBar(segments: [.init(id: "can", value: perDay / top * 100, color: perDay < usual ? Palette.tight : Palette.used)], height: 6)
                            }
                            GridRow {
                                Text("usual").font(.caption2).foregroundStyle(.secondary)
                                SegmentBar(segments: [.init(id: "usual", value: usual / top * 100, color: Palette.usual)], height: 6)
                            }
                        }
                        .accessibilityLabel("Can use \(perDay.share) a day; a usual day uses \(usual.share)")
                    }
                }
            }
        }
    }
}
