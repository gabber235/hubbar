import HubbarCore
import SwiftUI

/// How the outlook looks at a glance: a gauge symbol whose needle rises as it gets tighter, a dial
/// whose needle sits in the fine, tight, or out zone, a traffic light, or a dot in the outlook's
/// color.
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
            if content.pool(block.subject) != nil {
                if let figure = BlockView.figure(block, content) {
                    FigureView(figure: figure).help(OutlookBlock.help)
                }
            }
        }
    }
}
