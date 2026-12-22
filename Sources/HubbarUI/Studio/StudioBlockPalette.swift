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

    static let width: CGFloat = 560
    static let maxHeight: CGFloat = 360

    var body: some View {
        let target = insertAt?.target ?? insertTarget
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Add a block").font(.headline)
                    Text(insertAt == nil
                        ? "Drag one onto a column, menu bar or hover panel. A click adds it to \(targetLabel(target))."
                        : "A click adds it here, in \(targetLabel(target)).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search blocks", text: $search)
                        .textFieldStyle(.plain)
                }
                .font(.callout)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(width: 170)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Button(action: close) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close (Escape)")
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(shown(for: target)) { template in
                        tile(template, into: target)
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollDisabled(dragging != nil)
        }
        .padding(14)
        .frame(width: Self.width)
        .frame(maxHeight: Self.maxHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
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

    private func tile(_ template: Block, into target: SurfaceTarget) -> some View {
        let face = template.face
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: face.symbol).foregroundStyle(Palette.used)
                Text(Self.title(template))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            Text(face.summary)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(9)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
        .opacity(dragging == template ? 0.45 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture {
            if let id = layout.insert(template.placed(on: target.surface, id: UUID().uuidString), into: target, at: insertAt?.index ?? layout[target].count) {
                selection = .block(id)
            }
            if insertAt != nil { close() }
        }
        .studioBlockDrag(.palette(template), space: rootSpace, callbacks: dragCallbacks)
        .help(face.summary)
        .findable("tile:\(template.id)")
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
            "the hover panel \(layout.hoverPanels.first { $0.id == panelID }?.name ?? panelID)"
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
