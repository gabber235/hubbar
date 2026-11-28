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
        case .pace: PaceBlock.View(block: block, content: content)
        case .perDay: PerDayBlock.View(block: block, content: content)
        case .today: TodayBlock.View(block: block, content: content)
        case .pastDays: PastDaysBlock(block: block, content: content)
        case .spend: SpendBlock.View(block: block, content: content)
        case .models: ModelsBlock(block: block, content: content)
        case .chance: ChanceBlock.View(block: block, content: content)
        case .reset: ResetBlock.View(block: block, content: content)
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
        case .pace: PaceBlock.text(block, content)
        case .perDay: PerDayBlock.text(block, content)
        case .today: TodayBlock.text(block, content)
        case .spend: SpendBlock.text(block, content)
        case .models: ModelsBlock.text(block, content)
        case .chance: ChanceBlock.text(block, content)
        case .reset: ResetBlock.text(block, content)
        default: nil
        }
    }
}

extension Date {
    /// "in 3 days", "in 5 hours", "in 20 minutes": how far ahead, in its largest whole unit.
    func distance(from now: Date) -> String {
        let seconds = max(0, timeIntervalSince(now))
        if seconds >= 2 * 86_400 { return "in \(Int(seconds / 86_400)) days" }
        if seconds >= 2 * 3600 { return "in \(Int(seconds / 3600)) hours" }
        return "in \(Int(seconds / 60)) minutes"
    }

    /// "10:01" within a day of `now`, "Tue 10:01" further out.
    func moment(from now: Date) -> Text {
        timeIntervalSince(now) < 86_400
            ? Text(self, format: .dateTime.hour().minute())
            : Text(self, format: .dateTime.weekday(.abbreviated).hour().minute())
    }
}

extension Double {
    var percent: String { "\(Int(rounded()))%" }
    /// Like `percent`, with one decimal below ten so a small share does not read as nothing: "0.3%", "12%".
    var share: String {
        abs(self) >= 9.95 ? percent : "\(formatted(.number.precision(.fractionLength(0 ... 1)).locale(Locale(identifier: "en_US"))))%"
    }
    /// Whole dollars: "$412".
    var dollars: String { formatted(.currency(code: "USD").precision(.fractionLength(0)).locale(Locale(identifier: "en_US"))) }
}

