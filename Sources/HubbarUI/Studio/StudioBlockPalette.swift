import HubbarCore
import SwiftUI

/// The blocks a person can add, as a panel over the canvas. Block in the Add menu opens it to drag
/// blocks anywhere, where a click adds to the surface last edited; a column's plus line opens it
/// for that exact spot, where a click adds there and closes it. Typing in its search field keeps
/// the blocks whose name or line fits.
struct StudioBlockPalette: View {
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: StudioSelection?
    let activeTarget: SurfaceTarget?
    /// The spot a plus line opened the panel for, or nil when the toolbar opened it.
    var insertAt: StudioBlockDrag.DropTarget? = nil
    let dragCallbacks: StudioDragCallbacks
    /// The palette's block being dragged, if any.
    let dragging: Block?
    let rootSpace: String
    let close: () -> Void

    @State private var search = ""
    /// The tile under the pointer, which the panel explains.
    @State private var pointed: Block?

    static let width: CGFloat = 560
    static let maxHeight: CGFloat = 400

    var body: some View {
        let target = insertAt?.target ?? insertTarget
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Add a block").font(Scale.compact).accessibilityAddTraits(.isHeader)
                Text("to \(targetLabel(target))").font(Scale.body).foregroundStyle(Palette.caption).lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.caption)
                    TextField("Search blocks", text: $search)
                        // Return adds the best fit, so a block is a few letters away.
                        .onSubmit { if let best = shown(for: target).first, !search.isEmpty { add(best, to: target) } }
                }
                .fieldFace()
                .frame(width: 170)
                IconButton("xmark", "Close", .close, action: close)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let shown = shown(for: target)
                    if shown.isEmpty {
                        Text(search.isEmpty ? "No block fits here" : "Nothing fits \"\(search)\"").font(Scale.body).foregroundStyle(Palette.caption)
                    } else if search.isEmpty {
                        ForEach(Block.Topic.allCases, id: \.self) { topic in
                            let own = shown.filter { $0.subject.topic == topic }
                            if !own.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(topic.listTitle).font(Scale.small.weight(.medium)).foregroundStyle(Palette.caption).accessibilityAddTraits(.isHeader)
                                    grid(own, into: target) { $0.isList ? "All in a list" : $0.face.title }
                                }
                            }
                        }
                    } else {
                        grid(shown, into: target, title: Self.title)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .scrollDisabled(dragging != nil)
            Text(pointed?.face.summary ?? "Click to add, or drag it where you want it. Return adds the first one found.")
                .font(Scale.small)
                .foregroundStyle(Palette.caption)
                .lineLimit(1)
        }
        .padding(14)
        .frame(width: Self.width)
        .frame(maxHeight: Self.maxHeight)
        .environment(\.rowsAcross, 3)
        .studioPanel()
    }

    private func grid(_ blocks: [Block], into target: SurfaceTarget, title: @escaping (Block) -> String) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(blocks) { tile($0, title: title($0), into: target) }
        }
    }

    /// One of each kind of block, by what it is about: a list, then each metric.
    static let templates: [Block] = Block.Topic.allCases.flatMap { topic in
        [Block(id: "each \(topic.rawValue)", each: topic)] + MetricInfo.all.filter { $0.topic == topic }.map {
            Block(id: "\(topic.rawValue) \($0.metric.rawValue)", $0.metric, about: .follow(topic))
        }
    }

    /// The blocks the surface takes whose name, topic or line fits the search, best fit first.
    private func shown(for target: SurfaceTarget) -> [Block] {
        StudioCommand.ranked(Self.templates.filter { layout.takes($0, at: target) }, by: search, title: Self.title, detail: { $0.face.summary })
    }

    /// Several topics have a name, a use or a spend, so a machine's, credit's or account's says whose.
    static func title(_ template: Block) -> String {
        guard !template.isList, let topic = template.subject.topic, topic != .budget else { return template.face.title }
        return "\(topic.noun.split(separator: " ")[0].capitalized) \(template.face.title)"
    }

    private func tile(_ template: Block, title: String, into target: SurfaceTarget) -> some View {
        let face = template.face
        let shape = Corner.shape(8)
        return HStack(spacing: 8) {
            Image(systemName: face.symbol).font(Scale.body).foregroundStyle(Palette.caption).frame(width: 18)
            Text(title).font(Scale.body.weight(.medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background(pointed == template ? AnyShapeStyle(Ground.tint) : AnyShapeStyle(Ground.well), in: shape)
        .overlay(shape.strokeBorder(pointed == template ? Ground.control : Ground.edge))
        .opacity(dragging == template ? 0.45 : 1)
        .contentShape(shape)
        .onHover { inside in
            if inside { pointed = template } else if pointed == template { pointed = nil }
        }
        .onTapGesture { add(template, to: target) }
        .reachable(corner: 8, press: { add(template, to: target) })
        .studioBlockDrag(.palette(template), space: rootSpace, callbacks: dragCallbacks)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(face.summary)
        .accessibilityIdentifier("tile:\(template.id)")
    }

    private func add(_ template: Block, to target: SurfaceTarget) {
        if let id = layout.insert(template.placed(on: target.surface, id: UUID().uuidString), into: target, at: insertAt?.index ?? layout[target].count) {
            selection = .block(id)
        }
        if insertAt != nil { close() }
    }

    /// Where a click adds a block: the surface last edited, else the first item's first column.
    private var insertTarget: SurfaceTarget {
        if let activeTarget, layout.targetExists(activeTarget) { return activeTarget }
        if let item = layout.items.first, let column = item.columns.first {
            return .column(itemID: item.id, columnID: column.id)
        }
        return .menuBar(itemID: layout.items.first?.id ?? "main")
    }

    private func targetLabel(_ target: SurfaceTarget) -> String {
        switch target {
        case let .menuBar(itemID):
            "the menu bar of \(layout.items.first { $0.id == itemID }?.name ?? itemID)"
        case let .column(itemID, columnID):
            columnLabel(itemID: itemID, columnID: columnID)
        case let .hover(panelID):
            "\(layout.hoverPanels.first { $0.id == panelID }?.name ?? panelID)"
        }
    }

    private func columnLabel(itemID: String, columnID: String) -> String {
        guard let item = layout.items.first(where: { $0.id == itemID }),
              let index = item.columns.firstIndex(where: { $0.id == columnID }) else { return "a column" }
        return "\(item.columns[index].shownTitle(at: index)) in \(item.name)"
    }
}

extension Block {
    /// A palette's block as it lands on `surface`: narrow in a menu bar, where a list shows only
    /// its first number for each.
    func placed(on surface: Surface, id: String) -> Block {
        var block = self
        block.id = id
        block.width = surface == .menuBar ? .compact : isList ? .wide : .regular
        if surface == .menuBar, isList, let topic = subject.topic {
            block.shows = [Shown(topic == .machine ? .cpu : topic == .credit ? .balance : topic == .budget ? .outlook : .used)]
        }
        return block
    }
}
