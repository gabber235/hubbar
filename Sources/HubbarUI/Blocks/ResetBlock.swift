import HubbarCore
import SwiftUI

/// When the pool's room comes back: its earliest member's reset.
@MainActor
enum ResetBlock {
    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        guard let pool = content.pool(block.subject), let reset = content.resetsAt(pool) else { return nil }
        switch block.width {
        case .compact: return reset.timeIntervalSince(content.now) < 86_400
            ? Text(reset, format: .dateTime.hour().minute())
            : Text(reset, format: .dateTime.weekday(.abbreviated))
        case .regular: return Text("resets \(reset.moment(from: content.now))")
        case .wide: return Text("resets \(reset.moment(from: content.now)), \(reset.distance(from: content.now))")
        }
    }
}
