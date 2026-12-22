import HubbarCore
import SwiftUI

// The pieces the block inspector is built from. Every choice is a tile that shows its result,
// so the inspector reads as a set of previews rather than a form.

/// A titled group of the inspector, with an optional note under it.
struct InspectorSection<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Scale.body.weight(.semibold))
            content
            if let note {
                Note(note)
            }
        }
    }
}

/// The selected block as it looks on its surface, or why it shows nothing now.
struct Hero: View {
    let block: Block
    let surface: Surface
    let content: MenuContent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Group {
            if !BlockView.shows(block, content, on: surface) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(NoNumbers.reason(block)).font(Scale.body.weight(.medium))
                    Note("It shows in the menu once there is something to say.")
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if surface == .menuBar {
                TilePreview(block: block, surface: surface, content: content, anchor: .center)
                    .padding(.horizontal, 14)
                    .frame(height: 56)
            } else {
                // The block at its width in the menu.
                BlockView(block: block, content: content)
                    .allowsHitTesting(false)
                    .frame(maxWidth: Self.width(block) - 32, alignment: .leading)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Ground.well)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Ground.edge))
    }

    /// The block's width in the menu, so the preview keeps its real proportions.
    static func width(_ block: Block) -> CGFloat {
        if block.takesRow { return 300 }
        return switch block.width {
        case .wide: 300
        case .regular: 160
        case .compact: 110
        }
    }
}

/// A block drawn small for a choice's tile: the menu bar item at its size, or the menu block
/// with its title left out, cut off softly when tall.
struct TilePreview: View {
    let block: Block
    let surface: Surface
    let content: MenuContent
    /// Where the larger drawing grows from; a tile's left edge stays put, so nothing is cut off.
    var anchor: UnitPoint = .leading

    var body: some View {
        Group {
            if surface == .menuBar {
                // Menu bar items are tiny; drawn larger, the differences between tiles show. One about
                // every budget is as long as there are budgets, so it only grows while it fits and
                // fades out where the tile ends.
                ViewThatFits(in: .horizontal) {
                    ForEach([1.4, 1], id: \.self) { Scaled(by: $0) { face } }
                    Color.clear
                        .frame(height: 22)
                        .overlay(alignment: .leading) { face }
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.85), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                }
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: anchor == .center ? .center : .leading, vertical: .center))
            } else {
                BlockView(block: block, content: content)
                    .environment(\.blockTitleHidden, true)
                    .frame(maxWidth: .infinity, maxHeight: 96, alignment: .topLeading)
                    .clipped()
            }
        }
        .allowsHitTesting(false)
    }

    private var face: some View {
        BlockFace(block: block, surface: surface, content: content).fixedSize()
    }
}

/// Choices in a grid of equal tiles.
struct Gallery<Content: View>: View {
    let columns: Int
    @ViewBuilder let content: Content

    var body: some View {
        // Rows that size to their tallest tile, the way the menu's rows of blocks do, so the
        // tiles side by side share one height.
        Group(subviews: content) { tiles in
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(stride(from: 0, to: tiles.count, by: columns)), id: \.self) { start in
                    let row = tiles[start ..< min(start + columns, tiles.count)]
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(row) { $0.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
                        ForEach(0 ..< columns - row.count, id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// One choice: its result drawn in a tile, its name under it. The chosen one carries the accent
/// ring, and a check beside its name, where it covers nothing.
struct ChoiceTile<Preview: View>: View {
    let label: String
    let selected: Bool
    @ViewBuilder let preview: Preview
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                preview
                    .frame(maxWidth: .infinity, minHeight: 52, maxHeight: .infinity, alignment: .leading)
                    .padding(10)
                    .clipShape(shape)
                    .background(Ground.well, in: shape)
                    .overlay(shape.strokeBorder(selected ? Color.accentColor : hovering ? Ground.control : Ground.edge, lineWidth: selected ? 2 : 1))
                HStack(spacing: 4) {
                    Text(label)
                        .font(Scale.small.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Palette.caption)
                        .lineLimit(1)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.white, Color.accentColor)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(.leading, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// What an "about" tile shows: a symbol for the kind of choice, and which one it means now.
struct SubjectFace: View {
    let symbol: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.primary.opacity(0.6))
            Text(verbatim: detail).font(Scale.body).lineLimit(1)
        }
    }
}

/// One of a list to choose from, with a check when chosen.
struct ChoiceRow: View {
    let title: String
    var detail: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(Scale.small.weight(.medium))
                        .foregroundStyle(Palette.caption)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Ground.tint, in: Capsule())
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Rows in one rounded group, a hairline between them.
struct RowGroup<Item, Row: View>: View {
    let rows: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, item in
                if index > 0 { Divider() }
                row(item).padding(.horizontal, 12).padding(.vertical, 9)
            }
        }
        .font(Scale.body)
        .background(Ground.well, in: Corner.shape(Corner.group))
        .overlay(Corner.shape(Corner.group).strokeBorder(Ground.edge))
    }
}

/// One reorderable item shown in `OrderListSection`.
struct ReorderEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String?
}

/// Reorderable list with up/down controls and optional reset button, used for pools, accounts, and columns.
struct OrderListSection: View {
    let title: String
    var note: String?
    let entries: [ReorderEntry]
    let onReorder: ([String]) -> Void
    var onReset: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(Scale.body.weight(.semibold))
                Spacer()
                if let onReset {
                    Button("Reset", action: onReset).buttonStyle(.studio(.quiet))
                }
            }
            RowGroup(rows: Array(entries.enumerated())) { index, entry in
                HStack(spacing: 8) {
                    Text(entry.title)
                        .font(Scale.body)
                        .lineLimit(1)
                    if let detail = entry.detail, !detail.isEmpty {
                        Text(detail)
                            .font(Scale.small.weight(.medium))
                            .foregroundStyle(Palette.caption)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Ground.tint, in: Capsule())
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 2) {
                        IconButton("chevron.up", "Move up", size: 20) { move(from: index, to: index - 1) }.disabled(index == 0)
                        IconButton("chevron.down", "Move down", size: 20) { move(from: index, to: index + 1) }.disabled(index >= entries.count - 1)
                    }
                }
            }
            if let note {
                Note(note)
            }
        }
    }

    private func move(from source: Int, to destination: Int) {
        guard entries.indices.contains(source), entries.indices.contains(destination), source != destination else { return }
        var ids = entries.map(\.id)
        let moved = ids.remove(at: source)
        ids.insert(moved, at: destination)
        onReorder(ids)
    }
}

/// How much of a menu row a width takes: one of three slots, half, or all of it.
struct WidthDiagram: View {
    let width: Block.Width
    let selected: Bool

    var body: some View {
        let slots = switch width {
        case .compact: 3
        case .regular: 2
        case .wide: 1
        }
        HStack(spacing: 3) {
            ForEach(0 ..< slots, id: \.self) { index in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(index == 0 ? (selected ? Color.accentColor : Color.secondary.opacity(0.55)) : Color.primary.opacity(0.08))
            }
        }
        .frame(height: 18)
    }
}

/// How much text goes with a menu bar shape: none, the number, or the number and its word.
enum TextChoice: CaseIterable {
    case shape, number, word

    @MainActor
    init(_ use: MetricUse) {
        self = !use.isOn(.number) ? .shape : use.isOn(.word) ? .word : .number
    }

    var title: String {
        switch self {
        case .shape: "Shape only"
        case .number: "Number"
        case .word: "With word"
        }
    }

    var options: [BlockSetting.Key: String] {
        [.number: self == .shape ? "off" : "on", .word: self == .word ? "on" : "off"]
    }
}

extension Block.Width {
    var title: String { rawValue.capitalized }
}
