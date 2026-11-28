import HubbarCore
import SwiftUI

/// How much of the window is used against what usual days would have used by now: the answer to
/// "am I ahead of my normal?".
@MainActor
enum PaceBlock {
    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        guard let pool = content.pool(block.subject), let used = content.used(pool) else { return nil }
        guard let usual = content.stats[pool.id]?.usualUsed else { return Text(verbatim: block.width == .compact ? "…" : "learning") }
        let gap = used - usual
        let side = abs(gap) < 1 ? nil : gap > 0 ? "over" : "under"
        switch block.width {
        case .compact: return side.map { Text(verbatim: "\(abs(gap).share) \($0)") } ?? Text(verbatim: "on pace")
        case .regular: return side.map { Text(verbatim: "\(abs(gap).share) \($0) usual") } ?? Text(verbatim: "on pace")
        case .wide: return Text(verbatim: "\(used.share) used, usually \(usual.share) by now")
        }
    }

    /// Orange once the window runs ten points or more ahead of usual.
    static func color(_ block: Block, _ content: MenuContent) -> Color {
        guard let pool = content.pool(block.subject), let used = content.used(pool), let usual = content.stats[pool.id]?.usualUsed else { return .primary }
        return used - usual >= 10 ? .orange : .primary
    }

    /// Used now as a bar, with a tick where usual days would be by now.
    struct Marker: View {
        let block: Block
        let content: MenuContent

        var body: some View {
            if block.width != .compact, let pool = content.pool(block.subject), let used = content.used(pool), let usual = content.stats[pool.id]?.usualUsed {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.15))
                        Capsule().fill(PaceBlock.color(block, content) == .orange ? Color.orange : .accentColor)
                            .frame(width: width * min(used, 100) / 100)
                        Rectangle().fill(Color.primary)
                            .frame(width: 2, height: 10)
                            .offset(x: width * min(usual, 100) / 100 - 1)
                    }
                }
                .frame(height: 10)
                .accessibilityLabel("\(used.share) used, usually \(usual.share) by now")
            }
        }
    }
}
