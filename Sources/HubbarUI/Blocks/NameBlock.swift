import HubbarCore
import SwiftUI

/// The pool's name, large when wide, by its short name when compact, with when the pool resets
/// beside it when asked (the pop-up's title does by default).
struct NameBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let pool = content.pool(block.subject) {
            HStack(alignment: .firstTextBaseline) {
                switch block.width {
                case .wide: Text(pool.name).font(.system(size: 17, weight: .semibold, design: .rounded))
                case .regular: Text(pool.name).font(.headline)
                case .compact: Text(pool.short).font(.headline)
                }
                Spacer(minLength: 8)
                if block.isOn(.reset, on: .menu), let reset = content.resetsAt(pool) {
                    Text(verbatim: "resets \(content.moment(reset))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
        }
    }
}
