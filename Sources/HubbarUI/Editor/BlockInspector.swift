import HubbarCore
import SwiftUI

/// The selected block's settings, each shown the way it will look: the block large on its
/// surface, then whom it is about, what it shows, and how, every choice a tile drawn from live
/// data, so picking one is seeing it.
struct BlockInspector: View {
    let block: Block
    let surface: Surface
    let content: MenuContent
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: String?
    let rename: ((Pool, String, String) -> Void)?
    var reorderPools: (([String]) -> Void)?
    var reorderAccounts: (([String]) -> Void)?
    /// Which of the block's metrics the settings are of.
    @State private var editing = 0

    private var current: Block { layout.block(block.id) ?? block }
    private var topic: Block.Topic? { current.subject.topic }

    /// The metric being edited; a removed one hands over to the last.
    private var use: MetricUse? {
        let uses = current.uses(on: surface)
        return uses.first { $0.index == editing } ?? uses.last
    }

    var body: some View {
        ScrollView { form }
            .scrollIndicators(.never)
            .animation(.snappy(duration: 0.25), value: current)
    }

    /// Everything the inspector shows, top to bottom, without the scrolling.
    var form: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 14) {
                    Hero(block: current, surface: surface, content: content)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(current.face.title).font(.title3.weight(.semibold))
                        Text(current.face.summary).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let topic {
                    if surface.choosesSubject { about(topic) }
                    metrics(topic)
                }
                if let use { settings(use) }
                if surface != .menuBar, !current.takesRow { widths }
                if current.isList, surface != .menuBar, let topic { hoverPanels(topic) }
                orders
                names
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            removeButton
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
        }
    }

    // MARK: Whom and what

    /// Following one, keeping to one, each on its own and all added up are different kinds of
    /// choice, so they are tiles; which one comes after, only when it keeps to one.
    private func about(_ topic: Block.Topic) -> some View {
        let entities = content.entities(topic)
        let now = content.entities(.follow(topic)).first
        return InspectorSection("About") {
            Gallery(columns: 2) {
                subject(topic == .budget || topic == .account ? "\(topic.noun.capitalized) in use" : "First \(topic.noun)", "arrow.triangle.2.circlepath", now.map { "now \($0.name)" } ?? "none yet", .follow(topic))
                if let one = one ?? now ?? entities.first {
                    subject("One \(topic.noun)", "pin", self.one == nil ? "always the same" : one.name, .one(topic, one.key), selected: self.one != nil)
                }
                subject("Every \(topic.noun)", "list.bullet", surface == .menuBar ? "each by itself" : "a row for each", .each(topic))
                // Quotas are shares of different sizes, so only machines and credits add up.
                if topic == .machine || topic == .credit { subject("All added up", "sum", "one number", .all(topic)) }
            }
            if let one {
                RowGroup(rows: entities) { entity in
                    ChoiceRow(title: entity.name, detail: entity is Pool ? entity.short : nil, selected: entity.key == one.key) {
                        update { $0.subject = entity.subject }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// The one the block keeps to; a budget's later step is its budget.
    private var one: (any BlockEntity)? {
        guard case .one = current.subject else { return nil }
        return content.budgetRow(current.subject) ?? content.entities(current.subject).first
    }

    private func subject(_ label: String, _ symbol: String, _ detail: String, _ subject: Block.Subject, selected: Bool? = nil) -> some View {
        ChoiceTile(label: label, selected: selected ?? (current.subject == subject)) {
            SubjectFace(symbol: symbol, detail: detail)
        } action: {
            update { $0.subject = subject }
        }
    }

    /// What the block shows, one row each: a click picks which one the settings below are of.
    private func metrics(_ topic: Block.Topic) -> some View {
        let uses = current.uses(on: surface)
        let rest = MetricInfo.all.filter { info in
            info.topic == topic && !uses.contains { $0.shown.metric == info.metric } && !(current.isList && surface != .menuBar && info.place == .name)
        }
        return InspectorSection("Shows") {
            RowGroup(rows: uses) { shown in
                HStack(spacing: 8) {
                    Button { editing = shown.index } label: {
                        HStack(spacing: 8) {
                            Image(systemName: shown.info?.symbol ?? "").frame(width: 18).foregroundStyle(Palette.used)
                            Text(shown.info?.title ?? "")
                            Spacer()
                        }
                        .fontWeight(uses.count > 1 && shown.index == use?.index ? .semibold : .regular)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if uses.count > 1 {
                        Button { update { $0.shows.remove(at: shown.index) } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Stop showing \(shown.info?.title ?? "")")
                    }
                }
            }
            if !rest.isEmpty {
                Menu("Show more") {
                    ForEach(rest, id: \.metric) { info in
                        Button(info.title, systemImage: info.symbol) {
                            update { $0.shows.append(Block.Shown(info.metric)) }
                            editing = current.shows.count - 1
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }

    // MARK: How

    @ViewBuilder
    private func settings(_ use: MetricUse) -> some View {
        let settings = offered(use)
        let hasText = surface == .menuBar && settings.contains { $0.key == .number }
        let switches = settings.filter { $0.isSwitch && !(hasText && [.number, .word].contains($0.key)) }
            // Without a graph there is only the number.
            .filter { $0.key != .number || use.look != .none }
        ForEach(settings.filter { !$0.isSwitch }) { setting in
            InspectorSection(setting.title) {
                Gallery(columns: setting.key == .days && current.width == .wide ? 1 : 2) {
                    ForEach(setting.choices, id: \.self) { choice in
                        ChoiceTile(label: choice.label, selected: use.choice(setting.key) == choice.value) {
                            preview(use, setting.key, choice.value)
                        } action: {
                            set(use, [setting.key: choice.value])
                        }
                    }
                }
            }
        }
        // In the menu bar the number and its word read as one choice of how much text goes with
        // the shape.
        if hasText {
            InspectorSection("Text") {
                Gallery(columns: 1) {
                    ForEach(TextChoice.allCases.filter { $0 != .shape || use.look != .none }, id: \.self) { text in
                        ChoiceTile(label: text.title, selected: TextChoice(use) == text) {
                            TilePreview(block: only(use, text.options), surface: surface, content: content)
                        } action: {
                            set(use, text.options)
                        }
                    }
                }
            }
        }
        if !switches.isEmpty {
            InspectorSection("Details") {
                RowGroup(rows: switches) { setting in
                    // The label on the left and the switch at the far right, like System Settings.
                    HStack {
                        Text(setting.title)
                        Spacer(minLength: 12)
                        Toggle(setting.title, isOn: Binding(get: { use.isOn(setting.key) }, set: { set(use, [setting.key: $0 ? "on" : "off"]) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    /// The metric's settings without choices that would draw the same as another: days ahead stop
    /// at the reset, so two weeks shows nothing more than one when the reset is within a week.
    private func offered(_ use: MetricUse) -> [BlockSetting] {
        let ahead = content.pool(current.subject).flatMap { content.outlooks[$0.id]?.days.count } ?? 0
        return use.settings.filter { $0.key != .days || use.shown.metric != .days || ahead > 7 }
    }

    /// The block with this metric alone, set to `options`.
    private func only(_ use: MetricUse, _ options: [BlockSetting.Key: String]) -> Block {
        var block = current
        var shown = use.shown
        for (key, value) in options { shown.options[key.rawValue] = value }
        block.shows = [shown]
        return block
    }

    /// What a choice changes and nothing else: a look by its graph, a count by its number, a limit
    /// by its windows.
    @ViewBuilder
    private func preview(_ use: MetricUse, _ key: BlockSetting.Key, _ value: String) -> some View {
        let block = only(use, [key: value])
        let shown = MetricUse(block: block, index: 0, surface: surface)
        let entities = content.entities(current.subject)
        let readings = entities.first.map { shown.readings(of: $0, content) } ?? []
        if key == .window {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(readings.prefix(2).enumerated()), id: \.offset) { _, reading in
                    HStack(spacing: 6) {
                        Text(reading.window?.shortLabel ?? "").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(width: 20, alignment: .leading)
                        if let bar = reading.graph[.bar] { FigureView(figure: bar, size: .line) }
                        Text(verbatim: reading.value).font(.caption2.weight(.semibold)).monospacedDigit().fixedSize()
                    }
                }
            }
        } else if surface == .menuBar || key == .days {
            TilePreview(block: block, surface: surface, content: content)
        } else if key == .look, block.isList, value != Look.none.rawValue {
            // A list shows its look as the shapes of its first rows, without the words.
            VStack(alignment: .leading, spacing: 7) {
                ForEach(entities.prefix(3), id: \.key) { entity in
                    HStack(spacing: 6) {
                        ForEach(Array(shown.readings(of: entity, content).compactMap(shown.figure).enumerated()), id: \.offset) { _, figure in
                            FigureView(figure: figure, size: .row(width: 28))
                        }
                    }
                }
            }
        } else if key == .look, let figure = readings.first.flatMap(shown.figure) {
            FigureView(figure: figure.withoutLabels, size: .menu(height: 40))
                .frame(maxWidth: .infinity, maxHeight: 64)
                .clipped()
                .allowsHitTesting(false)
        } else if let reading = readings.first {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: reading.value)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(reading.tone.text)
                if key == .count, let unit = reading.unit {
                    Text(verbatim: unit).font(.callout).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }

    private var widths: some View {
        InspectorSection("Width") {
            Gallery(columns: 3) {
                ForEach(Block.Width.allCases, id: \.self) { width in
                    ChoiceTile(label: width.title, selected: current.width == width) {
                        WidthDiagram(width: width, selected: current.width == width)
                    } action: {
                        update { $0.width = width }
                    }
                }
            }
        }
    }

    // MARK: Around it

    @ViewBuilder
    private func hoverPanels(_ topic: Block.Topic) -> some View {
        let topic = topic == .account ? .budget : topic
        let panels = layout.hoverPanels.filter { $0.trigger.topic == nil || $0.trigger.topic == topic || $0.id == current.hoverPanelID }
        if !panels.isEmpty {
            InspectorSection("Hover Submenu") {
                RowGroup(rows: [("Menu default", nil)] + panels.map { ($0.name, $0.id as String?) }) { name, id in
                    ChoiceRow(title: name, selected: current.hoverPanelID == id) { update { $0.hoverPanelID = id } }
                }
            }
        }
    }

    @ViewBuilder
    private var orders: some View {
        if let reorderPools, current.subject == .each(.budget), content.budgetRows.count > 1 {
            OrderListSection(
                title: "Budget order",
                note: "Applies everywhere budgets are listed.",
                entries: content.budgetRows.map { ReorderEntry(id: $0.id, title: $0.name, detail: $0.short) },
                onReorder: reorderPools,
                onReset: { reorderPools([]) }
            )
        }
        if let reorderAccounts, current.subject == .each(.account), content.accounts.count > 1 {
            OrderListSection(
                title: "Account order",
                note: "Keeps accounts in your preferred order instead of sorting by activity.",
                entries: content.accounts.map { ReorderEntry(id: $0.id.rawValue, title: $0.shortName, detail: content.plans[$0.id]) },
                onReorder: reorderAccounts,
                onReset: { reorderAccounts([]) }
            )
        }
    }

    /// The budgets whose names this block shows.
    @ViewBuilder
    private var names: some View {
        let named = topic == .account || current.subject == .each(.budget) ? content.budgetRows : content.pool(current.subject).map { [$0] } ?? []
        if let rename, !named.isEmpty {
            InspectorSection(named.count == 1 ? "Budget name" : "Budget names", note: "The short name stands in where room is tight, like the menu bar.") {
                RowGroup(rows: named) { pool in
                    PoolNameRow(pool: pool, rename: rename).id("\(pool.id)/\(pool.name)/\(pool.short)")
                }
            }
        }
    }

    /// Removing ends the inspector, as the last thing in it.
    private var removeButton: some View {
        Button(role: .destructive) {
            layout.remove(block.id)
            selection = nil
        } label: {
            Label("Remove block", systemImage: "trash")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .foregroundStyle(Palette.out)
                .background(Palette.out.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Remove this block (Delete)")
    }

    private func set(_ use: MetricUse, _ options: [BlockSetting.Key: String]) {
        update { block in
            for (key, value) in options { block.shows[use.index].options[key.rawValue] = value }
        }
    }

    private func update(_ change: (inout Block) -> Void) {
        guard var current = layout.block(block.id) else { return }
        change(&current)
        layout.update(current)
    }
}

/// The inspector for one block, at its full length, so a still shows every setting at once.
public struct InspectorStill: View {
    @State private var layout: HubbarCore.Layout
    let block: Block
    let surface: Surface
    let content: MenuContent

    public init(block: Block, on surface: Surface, content: MenuContent) {
        var layout = content.layout
        if surface == .menuBar { layout.menuBar.append(block) } else { layout.menu.append(block) }
        _layout = State(initialValue: layout)
        self.block = block
        self.surface = surface
        self.content = content
    }

    public var body: some View {
        BlockInspector(block: block, surface: surface, content: content.with(layout), layout: $layout, selection: .constant(block.id), rename: { _, _, _ in })
            .form
            .frame(width: 340)
    }
}
