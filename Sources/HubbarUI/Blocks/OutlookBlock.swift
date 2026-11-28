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
            VStack(alignment: .leading, spacing: 1) {
                if block.width == .wide {
                    Text(pool.name).font(.callout).foregroundStyle(.secondary)
                }
                Self.answer(outlook, block.width, content.now)
                    .font(block.width == .wide ? .title.weight(.semibold) : .headline)
                    .foregroundStyle(Self.color(outlook))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if block.width == .wide, let outlook, outlook.runsOutAt == nil {
                    Text(verbatim: "\(((1 - outlook.runOutChance) * 100).percent) likely, if the rest goes like usual days")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fontDesign(.rounded)
            .frame(maxWidth: .infinity, alignment: .leading)
            .smoothly(value: outlook)
            .help("If the rest of this window goes like your usual days: how much room is left unused at the reset, or when the pool runs out.")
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
        case .compact: return Text("\(outlook.spare.percent) spare")
        case .regular: return Text("\(outlook.spare.percent) spare")
        case .wide: return Text("\(outlook.spare.percent) to spare")
        }
    }

    /// The text color for an outlook: plain when there is room, amber when it is tight, red when it runs out.
    static func color(_ outlook: PoolOutlook?) -> Color {
        guard let outlook else { return .secondary }
        if outlook.runsOutAt != nil { return Palette.out }
        return outlook.runOutChance >= 0.2 ? Palette.tight : .primary
    }

    /// The fill color for an outlook's graphs: the used color when there is room.
    static func tint(_ outlook: PoolOutlook) -> Color {
        let color = self.color(outlook)
        return color == .primary ? Palette.used : color
    }
}
