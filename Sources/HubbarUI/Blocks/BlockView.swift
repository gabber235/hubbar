import HubbarCore
import SwiftUI

/// Draws one block in the menu or the pop-up, by kind. A kind this version does not know draws
/// nothing.
struct BlockView: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        let wide = block.width == .wide
        let look = block.look(on: .menu)
        switch block.kind {
        case .name: NameBlock(block: block, content: content)
        case .used: UsedBlock.View(block: block, content: content)
        case .reset: ResetBlock.View(block: block, content: content)
        case .outlook: OutlookBlock.View(block: block, content: content)
        case .pools: PoolsBlock(block: block, content: content)
        case .accounts: AccountsBlock(block: block, content: content)
        case .gauge: GaugeBlock.View(block: block, content: content)
        case .pastDays: PastDaysBlock(block: block, content: content)
        case .days: DaysBlock(block: block, content: content)
        case .today:
            stat { pool in
                if look == .line {
                    TodayBlock.Graph(pool: pool, content: content, wide: wide)
                } else {
                    figure(pool, look)
                }
            }
        case .models:
            stat { ModelsBlock.graphic($0, content, figure: Self.figure(block, content), legend: block.isOn(.legend, on: .menu)) }
        case .machines:
            MachinesBlock(block: block, content: content)
        case .machineCPU:
            if let machine = content.machine(block.subject) {
                MachineCPUBlock.View(machine: machine, width: block.width)
            }
        case .machineMemory:
            if let machine = content.machine(block.subject) {
                MachineMemoryBlock.View(machine: machine, width: block.width)
            }
        case .machineDisk:
            if let machine = content.machine(block.subject) {
                MachineDiskBlock.View(machine: machine, width: block.width)
            }
        case .machineNetwork:
            if let machine = content.machine(block.subject) {
                MachineNetworkBlock.View(machine: machine, width: block.width)
            }
        case .machineProcesses:
            if let machine = content.machine(block.subject) {
                MachineProcessesBlock(machine: machine)
            }
        case .credits:
            CreditsBlock(block: block, content: content)
        case .creditBalance:
            if let credit = content.credit(block.subject) {
                CreditBalanceBlock.View(credit: credit, width: block.width)
            }
        case .creditBurn:
            if let credit = content.credit(block.subject) {
                CreditBurnBlock.View(credit: credit, width: block.width)
            }
        case .creditBreakdown:
            if let credit = content.credit(block.subject) {
                CreditBreakdownBlock(credit: credit)
            }
        default:
            stat { figure($0, look) }
        }
    }

    @ViewBuilder
    private func stat<Graphic: View>(@ViewBuilder graphic: @escaping (Pool) -> Graphic) -> some View {
        if let pool = content.pool(block.subject), let reading = Self.reading(block, content) {
            StatView(reading: reading, width: block.width) { graphic(pool) }
        }
    }

    @ViewBuilder
    private func figure(_ pool: Pool, _ look: Look) -> some View {
        if let figure = Self.figure(block, content) {
            FigureView(figure: figure, height: block.width == .wide ? 40 : 28)
        }
    }

    /// The block's reading, for the kinds that have one, counted the way it is set on `surface`.
    @MainActor
    static func reading(_ block: Block, _ content: MenuContent, on surface: Surface = .menu) -> Reading? {
        switch block.kind {
        case .machineCPU:
            return content.machine(block.subject).map(MachineCPUBlock.reading)
        case .machineMemory:
            return content.machine(block.subject).map(MachineMemoryBlock.reading)
        case .machineDisk:
            return content.machine(block.subject).flatMap(MachineDiskBlock.reading)
        case .machineNetwork:
            return content.machine(block.subject).flatMap(MachineNetworkBlock.reading)
        case .creditBalance:
            return content.credit(block.subject).map(CreditBalanceBlock.reading)
        case .creditBurn:
            return content.credit(block.subject).map(CreditBurnBlock.reading)
        default:
            break
        }
        guard let pool = content.pool(block.subject) else { return nil }
        let down = block.countsDown(on: surface)
        let window = block.windowSelection(on: surface)
        return switch block.kind {
        case .name: Reading(title: "Name", value: pool.name, help: pool.name)
        case .outlook: OutlookBlock.reading(pool, content, down: down)
        case .used: UsedBlock.reading(pool, content, down: down, window: window)
        case .pace: PaceBlock.reading(pool, content)
        case .perDay: PerDayBlock.reading(pool, content)
        case .today: TodayBlock.reading(pool, content)
        case .spend: SpendBlock.reading(pool, content)
        case .models: ModelsBlock.reading(pool, content)
        case .chance: ChanceBlock.reading(pool, content, down: down)
        case .reset: ResetBlock.reading(pool, content, down: down, window: window)
        case .days: DaysBlock.reading(pool, content)
        case .pastDays: PastDaysBlock.reading(pool, content, days: surface == .menuBar ? 7 : DaysBlock.count(block))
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
        case .machines: !content.machines.isEmpty
        case .machineCPU, .machineMemory: content.machine(block.subject) != nil
        case .machineDisk: content.machine(block.subject).map { !$0.snapshot.disks.isEmpty } ?? false
        case .machineNetwork: content.machine(block.subject)?.snapshot.network != nil
        case .machineProcesses:
            content.machine(block.subject).map { !$0.snapshot.topCPUProcesses.isEmpty || !$0.snapshot.t3Threads.isEmpty } ?? false
        case .credits: !content.credits.isEmpty
        case .creditBalance, .creditBurn: content.credit(block.subject) != nil
        case .creditBreakdown:
            content.credit(block.subject).map { !$0.breakdown.isEmpty } ?? false
        default: reading(block, content) != nil
        }
    }

    /// Kinds that always take a row of their own.
    static func takesRow(_ kind: Block.Kind) -> Bool {
        [.pools, .accounts, .machines, .machineProcesses, .credits, .creditBreakdown].contains(kind)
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
                // Blocks side by side share the tallest one's height; a graph that reads well
                // taller grows into it, the others keep their size at the bottom.
                HStack(alignment: .top, spacing: 20) {
                    ForEach(row) { block in
                        BlockView(block: block, content: content)
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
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
