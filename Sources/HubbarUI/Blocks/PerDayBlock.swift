import HubbarCore
import SwiftUI

/// How much a day can take from now on and still use the room up by the reset: the answer to
/// "can I use more?".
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
}
