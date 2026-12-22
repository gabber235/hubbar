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
            let rows = entities.map { RowContent(entity: $0, block: block, content: content) }
            let columns = ListColumns(rows)
            VStack(alignment: .leading, spacing: 0) {
                ListTitle(text: topic.listTitle)
                ForEach(rows) { ListRow(row: $0, columns: columns, block: block, content: content) }
            }
        } else if let entity = entities.first {
            VStack(alignment: .leading, spacing: 14) {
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
    @Environment(\.subjectNamed) private var subjectNamed

    var body: some View {
        let (width, number) = (use.block.width, use.isOn(.number))
        if use.info?.place == .name, let name = readings.first {
            HStack(alignment: .firstTextBaseline) {
                Text(name.value).font(width == .wide ? Scale.compact : Scale.body.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Scale.gap)
                if let caption = name.caption {
                    Text(verbatim: caption).font(Scale.small).foregroundStyle(Palette.caption).monospacedDigit().lineLimit(1).layoutPriority(1)
                }
            }
        } else if readings.count > 1 {
            ForEach(Array(readings.enumerated()), id: \.offset) { _, reading in
                WindowStatView(reading: reading, width: width, figure: use.figure(reading), number: number)
            }
        } else if let reading = readings.first {
            StatView(reading: titled(reading), width: width, figure: use.figure(reading), number: number, legend: use.isOn(.legend))
        }
    }

    /// "Mac Studio CPU" is "CPU" where the machine is named already.
    private func titled(_ reading: Reading) -> Reading {
        guard subjectNamed, let info = use.info, info.topic == .machine || info.topic == .credit else { return reading }
        var reading = reading
        reading.title = info.title
        return reading
    }
}

/// What one row of a list has to say, read once for the row and for the columns it shares.
@MainActor
struct RowContent: Identifiable {
    struct Item: Identifiable {
        let id: Int
        let use: MetricUse
        let readings: [Reading]
        let figures: [Figure]

        var tone: Reading.Tone { readings.map(\.tone).max { $0.weight < $1.weight } ?? .plain }
        /// Of several limits on one line no single tone would be true.
        var textTone: Reading.Tone { readings.count == 1 ? tone : .plain }
        @MainActor var label: String { use.info.map { $0.rowTitle ?? $0.title } ?? "" }
    }

    let entity: any BlockEntity
    let lead: [Item]
    let badges: [Item]
    let ends: [Item]
    let limits: [Item]
    nonisolated let id: String

    init(entity: any BlockEntity, block: Block, content: MenuContent) {
        self.entity = entity
        id = entity.key
        let items = block.uses(on: .menu).map { use in
            let readings = use.readings(of: entity, content)
            return Item(id: use.id, use: use, readings: readings, figures: readings.compactMap(use.figure))
        }.filter { !$0.readings.isEmpty }
        lead = items.filter { $0.use.info?.place == .lead }
        badges = items.filter { $0.use.info?.place == .badge }
        limits = items.filter(\.use.listsLimits)
        ends = items.filter { $0.use.info?.place == .end && !$0.use.listsLimits }
    }

    /// Several numbers that each need their name stand under the row's name, each over its own bar.
    var hasCells: Bool { ends.count > 1 && ends.contains { $0.use.info?.rowTitle != nil } }
    var texts: [Item] { ends.filter { $0.use.isOn(.number) } }
}

/// The texts of a list's columns over all its rows, so names, bars, percents and times each start
/// and end at one place from the first row to the last.
@MainActor
struct ListColumns {
    /// Always room for a full limit, so a number that grows moves nothing.
    var limitValues: Set<String> = ["100%"]
    var limitNames: Set<String> = []
    var limitResets: Set<String> = []
    var ends: [Int: Set<String>] = [:]
    /// Whether anything stands before the names.
    let hasLead: Bool

    /// "88%", or "12% left" where the list counts down.
    static func amount(_ reading: Reading) -> String { reading.unit == "left" ? "\(reading.value) left" : reading.value }

    init(_ rows: [RowContent]) {
        hasLead = rows.contains { !$0.lead.isEmpty || $0.entity is MachineState || $0.entity is CreditSnapshot }
        for row in rows {
            for reading in row.limits.flatMap(\.readings) where !reading.value.isEmpty {
                limitNames.insert(reading.window?.label ?? reading.title)
                limitValues.insert(Self.amount(reading))
                if let resets = reading.resets { limitResets.insert(resets) }
            }
            for item in row.texts where !row.hasCells { ends[item.id, default: []].insert(ListRow.text(item.readings, nil)) }
        }
    }
}

/// One of a list: its mark and name with what its block says about it at the end of the line, and
/// under it, where there is more, a cell per metric or a line per limit.
struct ListRow: View {
    let row: RowContent
    let columns: ListColumns
    let block: Block
    let content: MenuContent

    private var entity: any BlockEntity { row.entity }

    var body: some View {
        let drawn = row.ends.filter { !$0.figures.isEmpty }
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: Scale.gap) {
                leading
                ViewThatFits(in: .horizontal) {
                    title(detail: true) { _ in true }
                    title(detail: false) { _ in true }
                    // A saved reset is never what gives way.
                    title(detail: false) { $0.use.shown.metric == .savedResets }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
                if !row.hasCells {
                    if drawn.count == 1 { figures(drawn[0], .row(width: drawn[0].figures.count > 1 && !stacks(drawn[0]) ? 28 : 64)).layoutPriority(2) }
                    ForEach(row.texts) { end($0, first: $0.id == row.texts.first?.id) }
                }
            }
            Group {
                if row.hasCells {
                    RowCells(items: row.ends)
                } else if drawn.count > 1 {
                    HStack(spacing: Scale.gap) { ForEach(drawn) { figures($0, .line) } }
                }
                ForEach(row.limits) { LimitLines(use: $0.use, readings: $0.readings, columns: columns, content: content) }
            }
            .padding(.leading, indent)
        }
        .font(Scale.body)
        .modifier(HoverHighlight())
        .hoverPopUp(for: hovered, content: content, panelID: block.hoverPanelID)
    }

    // MARK: Its name

    /// What stands before the name: the provider's mark, or a dot that says how a machine or credit
    /// account is doing.
    @ViewBuilder
    private var leading: some View {
        let marks = row.lead.flatMap { $0.readings.compactMap { $0.graph[.symbol] } }
        if let mark = marks.first {
            FigureView(figure: mark, size: .row(width: 64)).foregroundStyle(Palette.caption)
                .frame(width: Self.markWidth)
                .help(row.lead.first?.readings.first?.help ?? "")
        } else if entity is MachineState || entity is CreditSnapshot {
            Circle().fill(content.staleness(of: entity) == nil ? (row.ends.first?.tone ?? .plain).fill : Palette.track).frame(width: 6, height: 6)
                .frame(width: Self.markWidth)
                .accessibilityHidden(true)
        } else if columns.hasLead {
            Color.clear.frame(width: Self.markWidth, height: 1)
        }
    }

    static let markWidth: CGFloat = 14
    /// The lines under a name start where the name does.
    private var indent: CGFloat { columns.hasLead ? Self.markWidth + Scale.gap : 0 }

    private func title(detail: Bool, badges shown: (RowContent.Item) -> Bool) -> some View {
        HStack(spacing: 6) {
            Text(entity.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            // Limits under their accounts say it at the account.
            if isBusy, Set(row.limits.flatMap(\.readings).map(\.account)).count < 2 { WorkingDot() }
            if detail, let member { Text(member).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1) }
            ForEach(row.badges.filter(shown)) { item in
                if let reading = item.readings.first { Badge(text: reading.row ?? reading.value + (reading.barUnit ?? "")).help(reading.help) }
            }
            if let state { StateWord(text: state) }
        }
    }

    /// The account behind a budget of one, where the budget goes by another name.
    private var member: String? {
        guard let pool = entity as? Pool, row.limits.contains(where: { $0.readings.first?.account != nil }) else { return nil }
        return content.onlyMember(of: pool).map(\.shortName).flatMap { $0 == pool.name ? nil : $0 }
    }

    /// Why it does not serve now, or how old its numbers are.
    private var state: String? {
        if let pool = entity as? Pool {
            // The end of the row says when a full limit is back already.
            return member(state: pool).flatMap { state in row.texts.contains { $0.readings.first?.row == state } ? nil : state }
        }
        return (entity as? Account).flatMap { content.state(of: $0) } ?? content.staleness(of: entity)
    }

    private func member(state pool: Pool) -> String? {
        guard !row.lead.isEmpty else { return nil }
        return content.onlyMember(of: pool).flatMap { content.state(of: $0) }
    }

    // MARK: The end of its line

    private func end(_ item: RowContent.Item, first: Bool) -> some View {
        let text = Self.text(item.readings, nil)
        return ColumnText(all: columns.ends[item.id] ?? [text]) {
            Text(verbatim: text)
                .foregroundStyle(item.textTone.weight > 0 || item.textTone == .quiet ? item.textTone.text : first ? .primary : Palette.caption)
                .contentTransition(.numericText())
        }
        .monospacedDigit()
        .fixedSize()
        .layoutPriority(2)
        .help(item.readings.first?.help ?? "")
    }

    private func figures(_ item: RowContent.Item, _ size: FigureSize) -> some View {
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
    private func stacks(_ item: RowContent.Item) -> Bool {
        entity is Pool && item.figures.count > 1 && [.bar, .cells].contains(item.use.look)
    }

    /// "38% spare", "CPU 12%"; several limits share a line only where their row has one: "5h 55% · 7d 88%".
    static func text(_ readings: [Reading], _ title: String?) -> String {
        let values = readings.count > 1
            ? readings.map { "\($0.window?.shortLabel ?? "") \($0.value)" }.joined(separator: " · ")
            : readings.first.map { $0.row ?? $0.value + ($0.barUnit ?? "") } ?? ""
        return title.map { "\($0) \(values)" } ?? values
    }

    private var isBusy: Bool {
        switch entity {
        case let account as Account: account.id == content.busy
        case let pool as Pool: content.members(of: pool).contains { $0.id == content.busy }
        default: false
        }
    }

    /// An account opens the panel of its budget.
    private var hovered: Block.Subject? {
        guard let account = entity as? Account else { return entity.subject }
        return content.pools.first { $0.accounts.contains(account.id) }?.subject
    }
}

/// The metrics of a row side by side in equal cells, each its name and number over its bar, so
/// every row's cells stand under each other.
private struct RowCells: View {
    let items: [RowContent.Item]

    var body: some View {
        // Fewer to a line where a name would be cut.
        ViewThatFits(in: .horizontal) {
            cells(columns: 3)
            cells(columns: 2)
        }
        .font(Scale.small)
        .monospacedDigit()
        .lineLimit(1)
    }

    private func cells(columns: Int) -> some View {
        // A text too long for a cell takes a line of its own.
        let long = items.filter { text($0).count > 10 }
        let short = items.filter { text($0).count <= 10 }
        let count = min(columns, short.count)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(stride(from: 0, to: short.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(short[start ..< min(start + columns, short.count)]) { item in
                        ZStack(alignment: .top) {
                            // As wide as the widest cell can get, so every row fits as many.
                            ForEach(short) { Text(verbatim: "\($0.label) 100%").hidden() }
                            cell(item)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    ForEach(0 ..< max(0, count - (short.count - start)), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
            }
            ForEach(long) { cell($0) }
        }
    }

    private func text(_ item: RowContent.Item) -> String { ListRow.text(item.readings, nil) }

    private func cell(_ item: RowContent.Item) -> some View {
        VStack(alignment: .leading, spacing: Scale.line) {
            HStack(spacing: Scale.line) {
                Text(item.label).foregroundStyle(Palette.caption)
                Spacer(minLength: 0)
                if item.use.isOn(.number) {
                    Text(verbatim: text(item)).foregroundStyle(item.textTone.text).fontWeight(item.textTone.weight > 0 ? .semibold : .regular)
                        .contentTransition(.numericText())
                        .layoutPriority(1)
                }
            }
            ForEach(Array(item.figures.enumerated()), id: \.offset) { _, figure in FigureView(figure: figure, size: .line) }
        }
        .help(item.readings.first?.help ?? "")
        .accessibilityElement(children: .combine)
    }
}

/// The limits of one row of a list, a line each: which it is, how much of it is used, and when it
/// resets. Limits of several accounts stand under the account they belong to.
private struct LimitLines: View {
    let use: MetricUse
    let readings: [Reading]
    let columns: ListColumns
    let content: MenuContent

    private struct Group: Identifiable {
        let id: Int
        let account: Account?
        var readings: [Reading]
    }

    private var groups: [Group] {
        readings.reduce(into: []) { groups, reading in
            if let last = groups.last, last.account?.id == reading.account {
                groups[groups.count - 1].readings.append(reading)
            } else {
                groups.append(Group(id: groups.count, account: content.accounts.first { $0.id == reading.account }, readings: [reading]))
            }
        }
    }

    var body: some View {
        let groups = groups
        VStack(alignment: .leading, spacing: 5) {
            ForEach(groups) { group in
                if groups.count > 1, let account = group.account {
                    owner(account).padding(.top, group.id == 0 ? 0 : 3)
                }
                ForEach(Array(group.readings.enumerated()), id: \.offset) { _, reading in line(reading) }
            }
        }
        .font(Scale.small)
        .monospacedDigit()
        .lineLimit(1)
    }

    private func owner(_ account: Account) -> some View {
        ViewThatFits(in: .horizontal) {
            owner(account, plan: true)
            owner(account, plan: false)
        }
    }

    private func owner(_ account: Account, plan showsPlan: Bool) -> some View {
        HStack(spacing: 6) {
            Text(account.shortName).fontWeight(.medium)
            if account.id == content.busy { WorkingDot() }
            if showsPlan, let plan = content.plans[account.id] { Badge(text: plan) }
            if let saved = content.savedResets[account.id], saved.count > 0 { Badge(text: saved.count == 1 ? "1 reset" : "\(saved.count) resets") }
            if let state = content.state(of: account) { StateWord(text: state) }
        }
    }

    @ViewBuilder
    private func line(_ reading: Reading) -> some View {
        let name = reading.window?.label ?? reading.title
        if reading.value.isEmpty {
            Text(name).foregroundStyle(Palette.caption)
        } else {
            // Every line of a list has the same columns, so all of them choose the same.
            ViewThatFits(in: .horizontal) {
                columns(name, reading, bar: true)
                columns(name, reading, bar: false)
                // Nothing fits a name this long: it is cut, and the bar stays.
                columns(name, reading, bar: true)
            }
            .help(reading.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name): \(reading.value) \(reading.unit ?? "")\(reading.resets.map { ", resets \($0)" } ?? "")")
        }
    }

    private func columns(_ name: String, _ reading: Reading, bar: Bool) -> some View {
        HStack(spacing: Scale.gap) {
            ColumnText(all: columns.limitNames, alignment: .leading) { Text(verbatim: name).foregroundStyle(Palette.caption).truncationMode(.middle) }
                .layoutPriority(1)
            if bar {
                SwiftUI.Group {
                    if let figure = use.figure(reading) { FigureView(figure: figure, size: .line) } else { Color.clear.frame(height: 1) }
                }
                .frame(minWidth: 24, idealWidth: 24, maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 0)
            }
            ColumnText(all: columns.limitValues) {
                Text(verbatim: ListColumns.amount(reading))
                    .foregroundStyle(reading.tone.weight > 0 ? reading.tone.text : .primary)
                    .fontWeight(reading.tone.weight > 0 ? .semibold : .regular)
                    .contentTransition(.numericText())
            }
            .layoutPriority(2)
            if !columns.limitResets.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 8, weight: .semibold)).opacity(reading.resets == nil ? 0 : 0.7)
                    ColumnText(all: columns.limitResets, alignment: .leading) { Text(verbatim: reading.resets ?? "") }
                }
                .foregroundStyle(Palette.caption)
                .layoutPriority(2)
            }
        }
    }
}

/// A small fact beside a name, like a plan.
private struct Badge: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Palette.caption)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Color.primary.opacity(0.08), in: Capsule())
            .lineLimit(1)
            .fixedSize()
    }
}

/// Why something does not serve now, or how old its numbers are.
private struct StateWord: View {
    let text: String

    var body: some View {
        Text(verbatim: text).font(Scale.small).foregroundStyle(Palette.tightText).lineLimit(1).fixedSize()
    }
}

/// On the account that serves requests now.
private struct WorkingDot: View {
    var body: some View {
        Circle().fill(Palette.used).frame(width: 6, height: 6).accessibilityLabel("Working now").help("Working now")
    }
}

extension MenuContent {
    /// Why an account does not serve now: "back 10:01".
    fileprivate func state(of account: Account) -> String? {
        switch account.status {
        case .active: nil
        case let .unavailable(until): until.map { "back \(moment($0))" } ?? "unavailable"
        case .disabled: "turned off"
        }
    }

    /// How old the numbers of a machine or credit account are, while its source does not answer.
    fileprivate func staleness(of entity: any BlockEntity) -> String? {
        guard entity is MachineState || entity is CreditSnapshot, sourceHealth[entity.key]?.errorMessage != nil else { return nil }
        return lastSeen[entity.key].map { ageWords(since: $0, now: now) } ?? "not answering"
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
            .font(MenuBarItem.font)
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
/// compact ones three. Rows about the same one stay together with air between them, under its name
/// said once; a hairline stands only where the subject changes.
struct BlockStack: View {
    let blocks: [Block]
    let content: MenuContent

    /// Rows in a line that are about one thing, or a list, or a mix.
    struct Section: Identifiable {
        var rows: [[Block]]
        /// Whom all of it is about, when that is one.
        var key: String?
        /// Its name, where nothing else says it.
        var heading: String?
        var id: String { rows.first?.first?.id ?? "" }
    }

    var body: some View {
        let sections = Self.sections(Self.rows(blocks.filter { BlockView.shows($0, content) }), content)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 {
                    Divider().padding(.vertical, 14)
                }
                VStack(alignment: .leading, spacing: Scale.block) {
                    if let heading = section.heading {
                        Text(heading).font(Scale.compact).lineLimit(1).truncationMode(.middle).padding(.bottom, -Scale.gap)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(Array(section.rows.enumerated()), id: \.element.first?.id) { index, row in
                        // Blocks side by side share the tallest one's height; a graph that reads well
                        // taller grows into it, the others keep their size.
                        HStack(alignment: .top, spacing: row[0].width == .compact ? 14 : 20) {
                            ForEach(row) { block in
                                BlockView(block: block, content: content)
                                    .frame(maxHeight: .infinity, alignment: .top)
                            }
                            // The last of many compact blocks keep the columns of the row above.
                            if index > 0, row[0].width == .compact {
                                ForEach(0 ..< max(0, section.rows[index - 1].count - row.count), id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.captionsReserved, captions(in: row))
                        .padding(.bottom, isName(row) ? -Scale.gap : 0)
                    }
                }
                .environment(\.subjectNamed, section.key != nil)
            }
        }
    }

    /// Whether any tile of a row has a caption, so the others leave its line free.
    private func captions(in row: [Block]) -> Bool {
        row.count > 1 && row.contains { block in
            content.entities(block.subject).contains { entity in
                block.uses(on: .menu).contains { $0.readings(of: entity, content).contains { $0.caption != nil } }
            }
        }
    }

    /// Whether a row is only the name of what is under it.
    private func isName(_ row: [Block]) -> Bool {
        row.count == 1 && !row[0].isList && row[0].uses(on: .menu).allSatisfy { $0.info?.place == .name }
    }

    static func sections(_ rows: [[Block]], _ content: MenuContent) -> [Section] {
        var sections: [Section] = []
        // Whom the last row named, so the next need not.
        var named: String?
        for row in rows {
            let subjects = row.map { block in content.entities(block.subject).map { "\(type(of: $0).topic) \($0.key)" } }
            let isList = row.contains(where: \.isList)
            let key = subjects.allSatisfy { $0.count == 1 && $0 == subjects[0] } ? subjects.first?.first : nil
            if !isList, let key, sections.last?.key == key {
                sections[sections.count - 1].rows.append(row)
            } else {
                let unnamed = !isList && key != nil && named != key && !row.contains(where: \.namesItsSubject)
                sections.append(Section(rows: [row], key: isList ? nil : key, heading: unnamed ? content.entities(row[0].subject).first?.name : nil))
            }
            named = key
        }
        return sections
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

private extension Block {
    /// Whether it says whom it is about by itself. A block on the budget in use is what the menu is
    /// about, so it needs no name.
    @MainActor
    var namesItsSubject: Bool {
        subject == .follow(.budget) || uses(on: .menu).contains { $0.info?.place == .name || ($0.info?.metric == .outlook && $0.isOn(.number)) }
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
