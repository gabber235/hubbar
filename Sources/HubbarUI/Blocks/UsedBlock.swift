import HubbarCore
import SwiftUI

/// How much of the pool's window is used now, as a bar. Wide adds when it resets.
struct UsedBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let pool = content.pool(block.subject), let used = content.used(pool) {
            VStack(alignment: .leading, spacing: 7) {
                BlockHeader(
                    title: pool.name,
                    value: Text(verbatim: used.percent),
                    detail: block.width == .wide ? content.resetsAt(pool).map { Text("resets \($0.moment(from: content.now))") } : nil,
                    help: "How much of \(pool.name)'s window is used now."
                )
                if block.width != .compact {
                    SegmentBar(segments: [.init(id: "used", value: used, color: Palette.used)])
                }
            }
        }
    }

    static func bar(_ block: Block, _ content: MenuContent) -> Text? {
        guard let pool = content.pool(block.subject), let used = content.used(pool) else { return nil }
        switch block.width {
        case .compact: return Text(used.percent)
        case .regular: return Text("\(used.percent) used")
        case .wide: return content.resetsAt(pool).map { Text("\(used.percent) used, resets \($0.moment(from: content.now))") } ?? Text("\(used.percent) used")
        }
    }
}
