import HubbarCore
import SwiftUI

/// The pool's name. Compact keeps its first three letters.
struct NameBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let pool = content.pool(block.subject) {
            Text(Self.name(pool, block.width)).font(block.width == .wide ? .title3.bold() : .headline)
        }
    }

    static func bar(_ block: Block, _ content: MenuContent) -> Text? {
        content.pool(block.subject).map { Text(name($0, block.width)) }
    }

    static func name(_ pool: Pool, _ width: Block.Width) -> String {
        width == .compact ? String(pool.name.prefix(3)) : pool.name
    }
}
