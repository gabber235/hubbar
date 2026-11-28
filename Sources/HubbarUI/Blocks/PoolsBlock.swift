import HubbarCore
import SwiftUI

/// Every pool as a bar in three zones: used now (solid), what usual days add before the reset
/// (faint), and what stays spare (empty). A pool that runs out fills to the end in its warning
/// color. Each row opens the pool's pop-up on hover.
struct PoolsBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(content.pools) { pool in
                PoolRow(pool: pool, content: content)
            }
            HStack(spacing: 12) {
                Legend(color: Palette.used, label: "used")
                Legend(color: Palette.usual, label: "usual until reset")
                Legend(color: Palette.track, label: "spare")
            }
            .padding(.top, 4)
        }
    }
}

private struct PoolRow: View {
    let pool: Pool
    let content: MenuContent
    @State private var hovering = false

    var body: some View {
        let outlook = content.outlooks[pool.id]
        let used = content.used(pool) ?? 0
        let headed = outlook.map { $0.runsOutAt != nil ? 100 : 100 - $0.spare } ?? used
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(pool.name).font(.callout.weight(.medium))
                Spacer()
                OutlookBlock.answer(outlook, .regular, content.now)
                    .font(.callout)
                    .foregroundStyle(OutlookBlock.color(outlook))
                    .contentTransition(.numericText())
            }
            .fontDesign(.rounded)
            .monospacedDigit()
            SegmentBar(segments: [
                .init(id: "used", value: used, color: outlook?.runsOutAt != nil ? Palette.out : Palette.used),
                .init(id: "usual", value: max(0, min(headed, 100) - used), color: outlook?.runsOutAt != nil ? Palette.out.opacity(0.3) : Palette.usual),
            ], height: 6)
        }
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .offset(x: 14)
                .opacity(hovering ? 1 : 0)
        }
        .modifier(HoverHighlight())
        .onHover { hovering = $0 }
        .help("\(pool.name): \(used.percent) used now. Hover to see more.")
        .hoverPopUp(for: pool, content: content)
    }
}

struct Legend: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Capsule().fill(color).frame(width: 10, height: 4)
            Text(label)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}
