import HubbarCore
import SwiftUI

/// When the pool's room comes back. The ring shows how far the window has come.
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

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject), let reset = content.resetsAt(pool) {
                HStack(spacing: 8) {
                    if block.width != .compact, let progress = content.windowProgress(pool) {
                        Ring(value: progress, color: Color.secondary)
                    }
                    BlockHeader(
                        title: "Resets",
                        value: reset.moment(from: content.now),
                        detail: block.width == .wide ? Text(verbatim: reset.distance(from: content.now)) : nil,
                        help: "When this pool's room comes back. The ring shows how much of the window has passed."
                    )
                }
            }
        }
    }
}
