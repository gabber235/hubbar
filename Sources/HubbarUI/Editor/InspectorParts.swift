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
            Text(title).font(.subheadline.weight(.semibold))
            content
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The selected block large, on the surface it sits on: a stretch of menu bar over the desktop,
/// or a menu panel.
struct Hero: View {
    let block: Block
    let surface: Surface
    let content: MenuContent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Group {
            if surface == .menuBar {
                // A stretch of menu bar, the item in it drawn larger; no made-up desktop behind.
                TilePreview(block: block, surface: surface, content: content, anchor: .center)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.primary.opacity(0.05))
            } else {
                // One panel, the block on it at its width in the menu.
                BlockView(block: block, content: content)
                    .allowsHitTesting(false)
                    .frame(maxWidth: Self.width(block) - 32, alignment: .leading)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.07)))
    }

    /// The block's width in the menu, so the preview keeps its real proportions.
    static func width(_ block: Block) -> CGFloat {
        if BlockView.takesRow(block.kind) { return 300 }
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
                Group {
                    if MenuBarItem.shows(block, content) {
                        MenuBarItem(block: block, content: content)
                    } else {
                        Text(BlockInfo.of(block.kind).title).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .fixedSize()
                // Menu bar items are tiny; drawn larger, the differences between tiles show.
                .scaleEffect(1.4, anchor: anchor)
            } else {
                BlockView(block: block, content: content)
                    .environment(\.blockTitleHidden, true)
                    .frame(maxWidth: .infinity, maxHeight: 96, alignment: .topLeading)
                    .clipped()
            }
        }
        .allowsHitTesting(false)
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
                    .background(Color.primary.opacity(hovering ? 0.07 : 0.045), in: shape)
                    .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(hovering ? 0.14 : 0.06), lineWidth: selected ? 2 : 1))
                HStack(spacing: 4) {
                    Text(label)
                        .font(.caption.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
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

/// What an "about" tile shows: a symbol for the kind of choice, and which pool it means now.
struct SubjectFace: View {
    let symbol: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.primary.opacity(0.6))
            Text(verbatim: detail).font(.callout).lineLimit(1)
        }
    }
}

/// One pool in the list of pools a block can keep to: its name, its short name, and a check
/// when chosen.
struct PoolChoiceRow: View {
    let pool: Pool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(pool.name)
                Text(pool.short)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.07), in: Capsule())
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

/// A choice among names, as a capsule; the chosen one filled with the accent.
struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(selected ? Color.accentColor : Color.primary.opacity(hovering ? 0.1 : 0.06), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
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
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                if let onReset {
                    Button("Reset", action: onReset)
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            RowGroup(rows: Array(entries.enumerated())) { index, entry in
                HStack(spacing: 8) {
                    Text(entry.title)
                        .font(.callout)
                        .lineLimit(1)
                    if let detail = entry.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 2) {
                        Button {
                            move(from: index, to: index - 1)
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.caption2.weight(.semibold))
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        .help("Move up")

                        Button {
                            move(from: index, to: index + 1)
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.borderless)
                        .disabled(index >= entries.count - 1)
                        .help("Move down")
                    }
                }
            }
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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

    init(_ block: Block, _ surface: Surface) {
        self = !block.isOn(.number, on: surface) ? .shape : block.isOn(.word, on: surface) ? .word : .number
    }

    var title: String {
        switch self {
        case .shape: "Shape only"
        case .number: "Number"
        case .word: "With word"
        }
    }

    var number: String { self == .shape ? "off" : "on" }
    var word: String { self == .word ? "on" : "off" }
}

/// Lays its children out in rows, wrapping to the next row when one is full.
struct Flow: SwiftUI.Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(items: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] = []
        var items: [Int] = [], x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if !items.isEmpty, x + size.width > width {
                rows.append((items, y, x - spacing, height))
                y += height + spacing
                items = []; x = 0; height = 0
            }
            items.append(index)
            x += size.width + spacing
            height = max(height, size.height)
        }
        if !items.isEmpty { rows.append((items, y, x - spacing, height)) }
        return rows
    }
}
