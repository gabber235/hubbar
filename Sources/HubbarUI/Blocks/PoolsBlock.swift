import HubbarCore
import SwiftUI

/// Every pool as a bar: used now in full color, where usual days take it in light color, and the
/// answer on the right.
struct PoolsBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(content.pools) { pool in
                let outlook = content.outlooks[pool.id]
                let used = content.used(pool) ?? 0
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(pool.name).font(.subheadline.weight(.medium))
                        Spacer()
                        OutlookBlock.answer(outlook, .regular, content.now)
                            .font(.subheadline)
                            .foregroundStyle(OutlookBlock.color(outlook))
                            .monospacedDigit()
                    }
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        let headed = outlook.map { $0.runsOutAt != nil ? 100 : 100 - $0.spare } ?? used
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.15))
                            Capsule().fill(Color.accentColor.opacity(0.35)).frame(width: width * min(max(headed, used), 100) / 100)
                            Capsule().fill(Color.accentColor).frame(width: width * min(used, 100) / 100)
                        }
                    }
                    .frame(height: 6)
                }
                .hoverPopUp(for: pool, content: content)
            }
        }
    }
}
