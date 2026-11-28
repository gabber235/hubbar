import HubbarCore
import SwiftUI

/// A gauge whose needle says how the outlook looks: low with room to spare, high when it runs out.
@MainActor
enum GaugeBlock {
    static func symbol(_ outlook: PoolOutlook?) -> String {
        guard let outlook else { return "gauge.with.dots.needle.0percent" }
        if outlook.runsOutAt != nil { return "gauge.with.dots.needle.100percent" }
        return outlook.runOutChance >= 0.2 ? "gauge.with.dots.needle.67percent" : "gauge.with.dots.needle.33percent"
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject) {
                let outlook = content.outlooks[pool.id]
                Image(systemName: GaugeBlock.symbol(outlook))
                    .font(.title2)
                    .foregroundStyle(OutlookBlock.tone(outlook).fill)
                    .help(OutlookBlock.help)
            }
        }
    }
}
