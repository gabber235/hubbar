import HubbarCore
import SwiftUI

/// The share of simulated futures in which the pool runs out before it resets.
@MainActor
enum ChanceBlock {
    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        guard let pool = content.pool(block.subject) else { return nil }
        guard let outlook = content.outlooks[pool.id] else { return Text(verbatim: block.width == .compact ? "…" : "learning") }
        let chance = (outlook.runOutChance * 100).percent
        switch block.width {
        case .compact: return Text(verbatim: "\(chance) out")
        case .regular: return Text(verbatim: "\(chance) chance")
        case .wide: return Text(verbatim: "\(chance) chance to run out before the reset")
        }
    }

    static func color(_ block: Block, _ content: MenuContent) -> Color {
        OutlookBlock.color(content.pool(block.subject).flatMap { content.outlooks[$0.id] })
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject) {
                let outlook = content.outlooks[pool.id]
                HStack(spacing: 8) {
                    if block.width != .compact, let outlook {
                        Ring(value: outlook.runOutChance, color: OutlookBlock.tint(outlook))
                    }
                    BlockHeader(
                        title: "Run out chance",
                        value: outlook.map { Text(verbatim: ($0.runOutChance * 100).percent) } ?? Text(verbatim: "learning"),
                        color: ChanceBlock.color(block, content),
                        help: "In how many of hubbar's simulated futures, built from your usual days, this pool runs out before it resets."
                    )
                }
            }
        }
    }
}
