import HubbarCore
import SwiftUI

/// Today's use so far against what a usual day has used by this hour: a share of the pool once
/// that is known, dollars at list price before.
@MainActor
enum TodayBlock {
    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        guard let pool = content.pool(block.subject), let stats = content.stats[pool.id] else { return nil }
        func amount(_ dollars: Double) -> String { stats.percent(dollars)?.share ?? dollars.dollars }
        let spent = amount(stats.spentToday)
        let usual = stats.usualToday.map(amount)
        switch block.width {
        case .compact: return Text(verbatim: "\(spent) today")
        case .regular: return usual.map { Text(verbatim: "\(spent), usually \($0)") } ?? Text(verbatim: spent)
        case .wide: return usual.map { Text(verbatim: "\(spent) today, a usual day \($0) by now") } ?? Text(verbatim: "\(spent) used today")
        }
    }
}
