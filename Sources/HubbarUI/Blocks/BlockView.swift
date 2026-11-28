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
        case .pace: StatLine(block: block, title: "Pace", text: PaceBlock.text, color: PaceBlock.color(block, content), content: content) { PaceBlock.Marker(block: block, content: content) }
        case .perDay: StatLine(block: block, title: "Per day", text: PerDayBlock.text, content: content)
        case .today: StatLine(block: block, title: "Today", text: TodayBlock.text, content: content)
        case .pastDays: PastDaysBlock(block: block, content: content)
        case .spend: StatLine(block: block, title: "Spend", text: SpendBlock.text, content: content)
        case .models: ModelsBlock(block: block, content: content)
        case .chance: StatLine(block: block, title: "Run out", text: ChanceBlock.text, color: ChanceBlock.color(block, content), content: content)
        case .reset: StatLine(block: block, title: "Reset", text: ResetBlock.text, content: content)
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

/// A block that says one thing: compact and regular put a title on the left and the value on the
/// right; wide says it as one sentence, which carries its own context. Some add a small picture
/// under the line.
struct StatLine<Extra: View>: View {
    let block: Block
    let title: String
    let text: @MainActor (Block, MenuContent) -> Text?
    var color: Color = .primary
    let content: MenuContent
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        if let value = text(block, content) {
            VStack(alignment: .leading, spacing: 5) {
                if block.width == .wide {
                    value.font(.headline).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title).foregroundStyle(.secondary)
                        Spacer()
                        value.font(.headline).foregroundStyle(color)
                    }
                }
                extra()
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension StatLine where Extra == EmptyView {
    init(block: Block, title: String, text: @escaping @MainActor (Block, MenuContent) -> Text?, color: Color = .primary, content: MenuContent) {
        self.init(block: block, title: title, text: text, color: color, content: content) { EmptyView() }
    }
}
