import HubbarCore
import SwiftUI

/// Every pool on one line: its name, a small bar of where it stands and is headed, and the answer.
/// Each row opens the pool's pop-up on hover.
struct PoolsBlock: View {
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListTitle(text: "Pools")
            ForEach(content.pools) { pool in
                PoolRow(pool: pool, content: content)
            }
        }
    }
}

private struct PoolRow: View {
    let pool: Pool
    let content: MenuContent

    var body: some View {
        let outlook = content.outlooks[pool.id]
        HStack(spacing: 12) {
            Text(pool.name).lineLimit(1)
            Spacer(minLength: 8)
            PoolMeter(pool: pool, content: content, height: 5).frame(width: 64)
            Text(verbatim: OutlookBlock.answer(pool, content))
                .foregroundStyle(outlook == nil ? Color.secondary : OutlookBlock.tone(outlook) == .plain ? Color.secondary : OutlookBlock.tone(outlook).text)
                .frame(width: 92, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .font(.callout)
        .monospacedDigit()
        .modifier(HoverHighlight())
        .hoverPopUp(for: pool, content: content)
    }
}
