import HubbarCore
import SwiftUI

/// The pool's name. Wide is the pop-up's title, with when the pool resets beside it; compact is
/// the short name.
struct NameBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let pool = content.pool(block.subject) {
            switch block.width {
            case .wide:
                HStack(alignment: .firstTextBaseline) {
                    Text(pool.name).font(.system(size: 17, weight: .semibold, design: .rounded))
                    Spacer()
                    if let reset = content.resetsAt(pool) {
                        Text(verbatim: "resets \(content.moment(reset))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .help("When this pool's room comes back.")
                    }
                }
            case .regular: Text(pool.name).font(.headline)
            case .compact: Text(pool.short).font(.headline)
            }
        }
    }
}
