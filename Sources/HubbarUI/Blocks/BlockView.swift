import HubbarCore
import SwiftUI

/// Draws one block in a menu or a hover panel: its metrics under each other, or a list with a row
/// for each it is about. What this version does not know draws nothing.
struct BlockView: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        let entities = content.entities(block.subject)
        if block.isList, let topic = block.subject.topic {
            VStack(alignment: .leading, spacing: 0) {
                ListTitle(text: topic.listTitle)
                ForEach(entities, id: \.key) { ListRow(entity: $0, block: block, content: content) }
            }
        } else if let entity = entities.first {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(block.uses(on: .menu)) { use in
                    MetricView(use: use, readings: use.readings(of: entity, content))
                }
            }
        }
    }

    /// Whether the block has anything to draw, so an empty one does not leave a gap.
    @MainActor
    static func shows(_ block: Block, _ content: MenuContent, on surface: Surface = .menu) -> Bool {
        let entities = content.entities(block.subject)
        if block.isList, surface != .menuBar { return !entities.isEmpty }
        return block.uses(on: surface).contains { use in entities.contains { !use.readings(of: $0, content).isEmpty } }
    }
}

/// One metric in a menu: a name as a heading, one reading as a tile, several under each other.
private struct MetricView: View {
    let use: MetricUse
    let readings: [Reading]

    var body: some View {
        let (width, number) = (use.block.width, use.isOn(.number))
        if use.info?.place == .name, let name = readings.first {
            HStack(alignment: .firstTextBaseline) {
                Text(name.value).font(width == .wide ? .system(size: 17, weight: .semibold, design: .rounded) : .headline)
                Spacer(minLength: 8)
                if let caption = name.caption {
                    Text(verbatim: caption).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
            }
        } else if readings.count > 1 {
            ForEach(Array(readings.enumerated()), id: \.offset) { _, reading in
                WindowStatView(reading: reading, width: width, figure: use.figure(reading), number: number)
            }
        } else if let reading = readings.first {
            StatView(reading: reading, width: width, figure: use.figure(reading), number: number, legend: use.isOn(.legend))
        }
    }
}

/// One of a list on one line: its mark and name, then what its block shows about it. One graph
/// stands before the text; more go on a line of their own.
struct ListRow: View {
    let entity: any BlockEntity
    let block: Block
    let content: MenuContent

    @MainActor
    private struct Item: Identifiable {
        nonisolated let id: Int
        let use: MetricUse
        let readings: [Reading]
        let figures: [Figure]

        var tone: Reading.Tone { readings.map(\.tone).max { $0.weight < $1.weight } ?? .plain }
        /// Of several limits on one line no single tone would be true.
        var textTone: Reading.Tone { readings.count == 1 ? tone : .plain }
    }

    var body: some View {
        let items = block.uses(on: .menu).map { use in
            let readings = use.readings(of: entity, content)
            return Item(id: use.id, use: use, readings: readings, figures: readings.compactMap(use.figure))
        }.filter { !$0.readings.isEmpty }
        let limits = items.filter(\.use.listsLimits)
        let ends = items.filter { $0.use.info?.place == .end && !$0.use.listsLimits }
        let drawn = ends.filter { !$0.figures.isEmpty }
        let texts = ends.filter { $0.use.isOn(.number) }
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if let color = dot(ends.first?.tone ?? .plain) {
                    Circle().fill(color).frame(width: 6, height: 6)
                        .accessibilityLabel(entity is Account ? (isBusy ? "Serving requests now" : "Idle") : "")
                }
                ForEach(items.filter { $0.use.info?.place == .lead }) { item in
                    ForEach(Array(item.readings.compactMap { $0.graph[.symbol] }.enumerated()), id: \.offset) { _, mark in
                        FigureView(figure: mark, size: .row(width: 64)).foregroundStyle(.secondary)
                    }
                }
                Text(entity.name).fontWeight(entity is MachineState || entity is CreditSnapshot ? .medium : .regular).lineLimit(1)
                ForEach(items.filter { $0.use.info?.place == .badge }) { item in
                    if let reading = item.readings.first {
                        Text(verbatim: reading.value + (reading.barUnit ?? ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                            .lineLimit(1)
                            .fixedSize()
                            .help(reading.help)
                    }
                }
                if let account = entity as? Account, case let .unavailable(until) = account.status {
                    Text(verbatim: until.map { "back at \(content.moment($0))" } ?? "unavailable")
                        .font(.caption)
                        .foregroundStyle(Palette.tight)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if drawn.count == 1 { figures(drawn[0], .row(width: drawn[0].figures.count > 1 && !stacks(drawn[0]) ? 28 : 64)) }
                ForEach(texts) { item in
                    let leads = item.id == texts.first?.id && item.use.info?.rowTitle == nil
                    Text(verbatim: Self.text(item.readings, item.use.info?.rowTitle))
                        .font(leads ? .callout : .caption)
                        .foregroundStyle(item.textTone.weight > 0 ? item.textTone.text : leads && drawn.isEmpty ? .primary : .secondary)
                        .frame(minWidth: leads && drawn.count == 1 ? 92 : leads ? nil : 34, alignment: .trailing)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .layoutPriority(1)
                        .help(item.readings.first?.help ?? "")
                }
                .lineLimit(1)
            }
            if drawn.count > 1 {
                HStack(spacing: 8) { ForEach(drawn) { figures($0, .line) } }
            }
            ForEach(limits) { LimitLines(use: $0.use, readings: $0.readings) }
        }
        .font(.callout)
        .modifier(HoverHighlight())
        .hoverPopUp(for: hovered, content: content, panelID: block.hoverPanelID)
    }

    private func figures(_ item: Item, _ size: FigureSize) -> some View {
        let layout = stacks(item) ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(Array(item.figures.enumerated()), id: \.offset) { index, figure in
                FigureView(figure: figure, size: size)
                    .help(item.readings[safe: index]?.help ?? "")
                    .accessibilityLabel(item.readings[safe: index]?.help ?? "")
            }
        }
    }

    /// A budget's limits lie over each other, so they compare; an account's stand in line.
    private func stacks(_ item: Item) -> Bool {
        entity is Pool && item.figures.count > 1 && [.bar, .cells].contains(item.use.look)
    }

    /// "38% spare", "CPU 12%"; several limits share a line only where their row has one: "5h 55% · 7d 88%".
    static func text(_ readings: [Reading], _ title: String?) -> String {
        let values = readings.count > 1
            ? readings.map { "\($0.window?.shortLabel ?? "") \($0.value)" }.joined(separator: " · ")
            : readings.first.map { $0.row ?? $0.value + ($0.barUnit ?? "") } ?? ""
        return title.map { "\($0) \(values)" } ?? values
    }

    private var isBusy: Bool { (entity as? Account).map { $0.id == content.busy } ?? false }

    /// What the dot before the name says: whether an account is at work, or how a machine or
    /// credit account is doing. A budget's own graph says that already.
    private func dot(_ tone: Reading.Tone) -> Color? {
        switch entity {
        case is Pool: nil
        case is Account: isBusy ? Palette.used : Color.secondary.opacity(0.35)
        default: tone.fill
        }
    }

    /// An account opens the panel of its budget.
    private var hovered: Block.Subject? {
        guard let account = entity as? Account else { return entity.subject }
        return content.pools.first { $0.accounts.contains(account.id) }?.subject
    }
}

/// The limits of one row of a list, a line each: which it is, how much of it is used, and when it
/// resets.
private struct LimitLines: View {
    let use: MetricUse
    let readings: [Reading]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
            ForEach(Array(readings.enumerated()), id: \.offset) { _, reading in
                GridRow {
                    Text(verbatim: reading.window?.label ?? reading.title).foregroundStyle(.secondary).truncationMode(.middle)
                    if let figure = use.figure(reading) { FigureView(figure: figure, size: .line) }
                    Text(verbatim: reading.value)
                        .foregroundStyle(reading.tone.weight > 0 ? reading.tone.text : .primary)
                        .contentTransition(.numericText())
                        .fixedSize()
                        .gridColumnAlignment(.trailing)
                    Text(verbatim: reading.caption ?? "").foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.trailing)
                }
                .help(reading.help)
                .accessibilityElement(children: .combine)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .padding(.leading, 14)
    }
}

private extension Reading.Tone {
    /// How much it asks for attention.
    var weight: Int {
        switch self {
        case .plain, .quiet: 0
        case .tight: 1
        case .out: 2
        }
    }
}

/// A block as the studio shows it on `surface`: the block itself, or its name while it has
/// nothing to draw.
struct BlockFace: View {
    let block: Block
    let surface: Surface
    let content: MenuContent

    var body: some View {
        if surface == .menuBar {
            Group {
                if BlockView.shows(block, content, on: .menuBar) {
                    MenuBarItem(block: block, content: content)
                } else {
                    Text(block.face.title).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 13, weight: .medium))
            .monospacedDigit()
        } else if BlockView.shows(block, content) {
            BlockView(block: block, content: content)
        } else {
            Label(block.face.title, systemImage: block.face.symbol)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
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
            let fits = block.width == .compact ? 3 : 2
            if block.width != .wide, !block.takesRow, let last = rows.last, let first = last.first,
               first.width == block.width, !first.takesRow, last.count < fits {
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
