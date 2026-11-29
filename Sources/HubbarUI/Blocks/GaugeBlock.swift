import HubbarCore
import SwiftUI

/// How the outlook looks at a glance: a gauge symbol whose needle rises as it gets tighter, a dial
/// filled to where usual days take the pool by the reset, or a dot in the outlook's color.
@MainActor
enum GaugeBlock {
    static func symbol(_ outlook: PoolOutlook?) -> String {
        guard let outlook else { return "gauge.with.dots.needle.0percent" }
        if outlook.runsOutAt != nil { return "gauge.with.dots.needle.100percent" }
        return outlook.runOutChance >= 0.2 ? "gauge.with.dots.needle.67percent" : "gauge.with.dots.needle.33percent"
    }

    /// The gauge in its look; `small` is the menu bar's size.
    @ViewBuilder
    static func face(_ pool: Pool, _ content: MenuContent, look: Look, small: Bool) -> some SwiftUI.View {
        let outlook = content.outlooks[pool.id]
        let color = OutlookBlock.tone(outlook).fill
        switch look {
        case .dial:
            Dial(value: outlook.map { $0.runsOutAt != nil ? 1 : (100 - $0.spare) / 100 } ?? 0, color: color, size: small ? 15 : 34)
        case .dot:
            Circle().fill(color).frame(width: small ? 9 : 14, height: small ? 9 : 14)
        default:
            Image(systemName: symbol(outlook))
                .font(small ? .body : .title2)
                .foregroundStyle(color)
        }
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject) {
                GaugeBlock.face(pool, content, look: block.look(on: .menu), small: false)
                    .help(OutlookBlock.help)
            }
        }
    }
}
