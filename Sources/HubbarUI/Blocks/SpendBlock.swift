import HubbarCore
import SwiftUI

/// What the pool's use in this window would cost at list prices: a feel for what it is worth.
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
}
