import HubbarCore
import SwiftUI

/// If the rest goes like usual days: when the pool runs out, or how much is left unused at the
/// reset. In the menu, wide is the headline answer.
struct OutlookBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let pool = content.pool(block.subject) {
            let outlook = content.outlooks[pool.id]
            VStack(alignment: .leading, spacing: 2) {
                if block.width == .wide {
                    Text(pool.name).font(.subheadline).foregroundStyle(.secondary)
                }
                Self.answer(outlook, block.width, content.now)
                    .font(block.width == .wide ? .largeTitle.weight(.semibold) : .headline)
                    .foregroundStyle(Self.color(outlook))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func bar(_ block: Block, _ content: MenuContent) -> Text? {
        guard let pool = content.pool(block.subject) else { return nil }
        return answer(content.outlooks[pool.id], block.width, content.now)
    }

    static func answer(_ outlook: PoolOutlook?, _ width: Block.Width, _ now: Date) -> Text {
        guard let outlook else { return Text(width == .compact ? "…" : "learning") }
        if let runsOut = outlook.runsOutAt {
            switch width {
            case .compact: return Text("out \(runsOut, format: .dateTime.weekday(.abbreviated))")
            case .regular: return Text("out \(runsOut.moment(from: now))")
            case .wide: return Text("runs out \(runsOut.moment(from: now))")
            }
        }
        switch width {
        case .compact: return Text("+\(outlook.spare.percent)")
        case .regular: return Text("\(outlook.spare.percent) spare")
        case .wide: return Text("\(outlook.spare.percent) to spare")
        }
    }

    static func color(_ outlook: PoolOutlook?) -> Color {
        guard let outlook else { return .secondary }
        if outlook.runsOutAt != nil { return .orange }
        return outlook.runOutChance >= 0.2 ? .yellow : .primary
    }
}
