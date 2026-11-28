import HubbarCore
import SwiftUI

/// A gauge whose needle says how the outlook looks: low with room to spare, high when it runs out.
struct GaugeBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        Image(systemName: Self.symbol(content.pool(block.subject).flatMap { content.outlooks[$0.id] }))
            .font(.title2)
            .foregroundStyle(OutlookBlock.color(content.pool(block.subject).flatMap { content.outlooks[$0.id] }))
    }

    static func bar(_ block: Block, _ content: MenuContent) -> Text? {
        Text(Image(systemName: symbol(content.pool(block.subject).flatMap { content.outlooks[$0.id] })))
    }

    static func symbol(_ outlook: PoolOutlook?) -> String {
        guard let outlook else { return "gauge.with.dots.needle.0percent" }
        if outlook.runsOutAt != nil { return "gauge.with.dots.needle.100percent" }
        return outlook.runOutChance >= 0.2 ? "gauge.with.dots.needle.67percent" : "gauge.with.dots.needle.33percent"
    }
}
