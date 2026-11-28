import HubbarCore
import SwiftUI

/// How much of the window is used against what usual days would have used by now: the answer to
/// "am I ahead of my normal?". The graph is a bullet bar: the faint zone is where usual days would
/// be, the solid bar is where things are.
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

    /// Amber once the window runs ten points or more ahead of usual.
    static func color(_ block: Block, _ content: MenuContent) -> Color {
        guard let pool = content.pool(block.subject), let used = content.used(pool), let usual = content.stats[pool.id]?.usualUsed else { return .primary }
        return used - usual >= 10 ? Palette.tight : .primary
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject), let used = content.used(pool) {
                let usual = content.stats[pool.id]?.usualUsed
                VStack(alignment: .leading, spacing: 7) {
                    BlockHeader(
                        title: "Pace",
                        value: PaceBlock.text(block.about(.pool(pool.id)).sized(.compact), content),
                        detail: block.width == .wide ? usual.map { Text(verbatim: "usual \($0.share)") } : nil,
                        color: PaceBlock.color(block, content),
                        help: "How much of this window is used, against what your usual days would have used by this point. The faint zone is usual, the solid bar is now."
                    )
                    if block.width != .compact {
                        GeometryReader { geometry in
                            let width = geometry.size.width
                            ZStack(alignment: .leading) {
                                Capsule().fill(Palette.track).frame(height: 12)
                                if let usual {
                                    Capsule().fill(Palette.usual).frame(width: width * min(usual, 100) / 100, height: 12)
                                }
                                Capsule().fill(PaceBlock.color(block, content) == .primary ? Palette.used : Palette.tight)
                                    .frame(width: max(4, width * min(used, 100) / 100), height: 4)
                                    .padding(.leading, 0)
                            }
                            .frame(height: 12)
                            .smoothly(value: [used, usual ?? 0])
                        }
                        .frame(height: 12)
                        .accessibilityLabel(PaceBlock.text(block.about(.pool(pool.id)).sized(.wide), content) ?? Text(verbatim: ""))
                    }
                }
            }
        }
    }
}
