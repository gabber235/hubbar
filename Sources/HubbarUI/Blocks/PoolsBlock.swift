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
                PoolRow(pool: pool, content: content, look: block.look(on: .menu), answer: block.choice(.answer, on: .menu) ?? "outlook", hoverPanelID: block.options["hoverPanel"])
            }
        }
    }
}

extension PoolsBlock {
    /// What a pool's row answers: its outlook, or how much is used or left now.
    @MainActor
    static func answer(_ pool: Pool, _ content: MenuContent, _ answer: String) -> String {
        let used = content.used(pool)
        return switch answer {
        case "used": used.map { "\($0.percent) used" } ?? "unknown"
        case "left": used.map { "\((100 - $0).percent) left" } ?? "unknown"
        default: OutlookBlock.answer(pool, content)
        }
    }
}

/// A pool's small shape in a list: its zones as a bar or ring, or its use as cells.
struct PoolShape: View {
    let pool: Pool
    let content: MenuContent
    let look: Look

    var body: some View {
        switch look {
        case .ring: SegmentRing(segments: OutlookBlock.segments(pool, content), size: 12, line: 2.5)
        case .cells: Cells(value: (content.used(pool) ?? 0) / 100, color: OutlookBlock.tone(content.outlooks[pool.id]).fill, count: 10, cell: CGSize(width: 4, height: 9))
        default: PoolMeter(pool: pool, content: content, height: 5).frame(width: 64)
        }
    }
}

private struct PoolRow: View {
    let pool: Pool
    let content: MenuContent
    let look: Look
    let answer: String
    var hoverPanelID: String?

    var body: some View {
        let outlook = content.outlooks[pool.id]
        HStack(spacing: 12) {
            Text(pool.name).lineLimit(1)
            Spacer(minLength: 8)
            PoolShape(pool: pool, content: content, look: look)
            Text(verbatim: PoolsBlock.answer(pool, content, answer))
                .foregroundStyle(answer != "outlook" || outlook == nil || OutlookBlock.tone(outlook) == .plain ? Color.secondary : OutlookBlock.tone(outlook).text)
                .frame(width: 92, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .font(.callout)
        .monospacedDigit()
        .modifier(HoverHighlight())
        .hoverPopUp(for: pool, content: content, panelID: hoverPanelID)
    }
}
