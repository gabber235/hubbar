import HubbarCore
import SwiftUI

/// Draws one block in the menu, by kind. A kind this version does not know draws nothing.
struct BlockView: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        switch block.kind {
        case .name: NameBlock(block: block, content: content)
        case .used: UsedBlock(block: block, content: content)
        case .outlook: OutlookBlock(block: block, content: content)
        case .days: DaysBlock(block: block, content: content)
        case .pools: PoolsBlock(block: block, content: content)
        case .accounts: AccountsBlock(content: content)
        case .gauge: GaugeBlock(block: block, content: content)
        default: EmptyView()
        }
    }
}

/// The menu bar draws only text and symbols, so each block there is a piece of text, and the
/// pieces are joined into one label.
@MainActor
enum MenuBarText {
    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        switch block.kind {
        case .name: NameBlock.bar(block, content)
        case .used: UsedBlock.bar(block, content)
        case .outlook: OutlookBlock.bar(block, content)
        case .gauge: GaugeBlock.bar(block, content)
        default: nil
        }
    }
}

extension Date {
    /// "10:01" within a day of `now`, "Tue 10:01" further out.
    func moment(from now: Date) -> Text {
        timeIntervalSince(now) < 86_400
            ? Text(self, format: .dateTime.hour().minute())
            : Text(self, format: .dateTime.weekday(.abbreviated).hour().minute())
    }
}

extension Double {
    var percent: String { "\(Int(rounded()))%" }
}
