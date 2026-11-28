import HubbarCore
import SwiftUI

/// How much of the pool's window is used now. Compact: "4%"; regular: "4% used"; wide adds when it resets.
struct UsedBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let pool = content.pool(block.subject), let used = content.used(pool) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(pool.name).font(.headline)
                    Spacer()
                    Text(used.percent).monospacedDigit()
                }
                ProgressView(value: min(used, 100), total: 100).progressViewStyle(.linear)
                if block.width == .wide, let reset = content.resetsAt(pool) {
                    Text("resets \(reset.moment(from: content.now))").font(.caption).foregroundStyle(.secondary)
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
