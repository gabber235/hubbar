import HubbarCore
import SwiftUI

/// Draws one block in the menu or the pop-up, by kind. A kind this version does not know draws
/// nothing.
struct BlockView: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        let wide = block.width == .wide
        switch block.kind {
        case .name: NameBlock(block: block, content: content)
        case .outlook: OutlookBlock.View(block: block, content: content)
        case .pools: PoolsBlock(content: content)
        case .accounts: AccountsBlock(content: content)
        case .gauge: GaugeBlock.View(block: block, content: content)
        case .pastDays: PastDaysBlock(block: block, content: content)
        case .days: DaysBlock(block: block, content: content)
        case .used: stat(UsedBlock.reading) { UsedBlock.graphic($0, content) }
        case .pace: stat(PaceBlock.reading) { PaceBlock.graphic($0, content) }
        case .perDay: stat(PerDayBlock.reading) { PerDayBlock.graphic($0, content) }
        case .today: stat(TodayBlock.reading) { TodayBlock.Graph(pool: $0, content: content, wide: wide) }
        case .spend: stat(SpendBlock.reading) { SpendBlock.graphic($0, content, wide: wide) }
        case .models: stat(ModelsBlock.reading) { ModelsBlock.graphic($0, content, wide: wide) }
        case .chance: stat(ChanceBlock.reading) { ChanceBlock.graphic($0, content) }
        case .reset: stat(ResetBlock.reading) { ResetBlock.graphic($0, content) }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func stat<Graphic: View>(_ reading: (Pool, MenuContent) -> Reading?, @ViewBuilder graphic: @escaping (Pool) -> Graphic) -> some View {
        if let pool = content.pool(block.subject), let reading = reading(pool, content) {
            StatView(reading: reading, width: block.width) { graphic(pool) }
        }
    }

    /// The block's reading, for the kinds that have one.
    @MainActor
    static func reading(_ block: Block, _ content: MenuContent) -> Reading? {
        guard let pool = content.pool(block.subject) else { return nil }
        return switch block.kind {
        case .name: Reading(title: "Name", value: pool.name, help: pool.name)
        case .outlook: OutlookBlock.reading(pool, content)
        case .used: UsedBlock.reading(pool, content)
        case .pace: PaceBlock.reading(pool, content)
        case .perDay: PerDayBlock.reading(pool, content)
        case .today: TodayBlock.reading(pool, content)
        case .spend: SpendBlock.reading(pool, content)
        case .models: ModelsBlock.reading(pool, content)
        case .chance: ChanceBlock.reading(pool, content)
        case .reset: ResetBlock.reading(pool, content)
        case .days: DaysBlock.reading(pool, content)
        case .pastDays: PastDaysBlock.reading(pool, content)
        default: nil
        }
    }

    /// Whether the block has anything to draw, so an empty one does not leave a gap.
    @MainActor
    static func shows(_ block: Block, _ content: MenuContent) -> Bool {
        switch block.kind {
        case .pools: !content.pools.isEmpty
        case .accounts: !content.accounts.isEmpty
        case .gauge: content.pool(block.subject) != nil
        default: reading(block, content) != nil
        }
    }

    /// Kinds that always take a row of their own.
    static func takesRow(_ kind: Block.Kind) -> Bool {
        [.pools, .accounts].contains(kind)
    }
}

/// A surface's blocks in rows: a wide block takes a row alone, regular ones go two to a row and
/// compact ones three. Air and a hairline separate the rows; nothing inside a row is ruled.
struct BlockStack: View {
    let blocks: [Block]
    let content: MenuContent

    var body: some View {
        let rows = Self.rows(blocks.filter { BlockView.shows($0, content) })
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.first?.id) { index, row in
                if index > 0 {
                    Divider().padding(.vertical, 14)
                }
                HStack(alignment: .top, spacing: 20) {
                    ForEach(row) { block in
                        BlockView(block: block, content: content)
                    }
                }
            }
        }
    }

    /// Groups blocks into rows, keeping their order.
    static func rows(_ blocks: [Block]) -> [[Block]] {
        var rows: [[Block]] = []
        for block in blocks {
            let alone = block.width == .wide || BlockView.takesRow(block.kind)
            let fits = block.width == .compact ? 3 : 2
            if !alone, let last = rows.last, let first = last.first, first.width == block.width,
               first.width != .wide, !BlockView.takesRow(first.kind), last.count < fits {
                rows[rows.count - 1].append(block)
            } else {
                rows.append([block])
            }
        }
        return rows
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
