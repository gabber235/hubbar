import HubbarCore
import SwiftUI

/// Every pool on one line: its name, a small bar or ring of where it stands and is headed, and
/// the answer it is set to: the outlook, or how much is used or left now. Each row opens the
/// pool's pop-up on hover.
struct PoolsBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListTitle(text: "Pools")
            ForEach(content.pools) { pool in
                PoolRow(pool: pool, content: content, look: block.look(on: .menu), answer: block.choice(.answer, on: .menu) ?? "outlook")
            }
        }
    }
}

private struct PoolRow: View {
    let pool: Pool
    let content: MenuContent
    let look: Look
    let answer: String

    var body: some View {
        let outlook = content.outlooks[pool.id]
        let used = content.used(pool)
        HStack(spacing: 12) {
            Text(pool.name).lineLimit(1)
            Spacer(minLength: 8)
            if look == .ring {
                SegmentRing(segments: OutlookBlock.segments(pool, content), size: 12, line: 2.5)
            } else if look == .cells {
                Cells(value: (used ?? 0) / 100, color: OutlookBlock.tone(outlook).fill, count: 10, cell: CGSize(width: 4, height: 9))
            } else {
                PoolMeter(pool: pool, content: content, height: 5).frame(width: 64)
            }
            Group {
                switch answer {
                case "used": Text(verbatim: used.map { "\($0.percent) used" } ?? "unknown")
                case "left": Text(verbatim: used.map { "\((100 - $0).percent) left" } ?? "unknown")
                default: Text(verbatim: OutlookBlock.answer(pool, content))
                }
            }
            .foregroundStyle(answer != "outlook" || outlook == nil || OutlookBlock.tone(outlook) == .plain ? Color.secondary : OutlookBlock.tone(outlook).text)
                .frame(width: 92, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .font(.callout)
        .monospacedDigit()
        .modifier(HoverHighlight())
        .hoverPopUp(for: pool, content: content)
    }
}
