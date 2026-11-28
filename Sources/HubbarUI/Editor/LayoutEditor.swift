import HubbarCore
import SwiftUI

/// The layout editor: on the left the menu bar, the menu, and the hover pop-up drawn live from
/// real data; on the right the block palette, or the selected block's settings. Blocks are dragged
/// in from the palette, dragged around between gaps, and clicked to select.
public struct LayoutEditor: View {
    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    @State private var selection: String?

    public init(layout: Binding<HubbarCore.Layout>, content: MenuContent, selection: String? = nil) {
        _layout = layout
        self.content = content
        _selection = State(initialValue: selection)
    }

    public var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    MenuBarPreview(layout: $layout, content: preview, selection: $selection)
                    HStack(alignment: .top, spacing: 24) {
                        BlockColumn(surface: .menu, width: 320, layout: $layout, content: preview, selection: $selection)
                        BlockColumn(surface: .hover, width: 260, layout: $layout, content: preview, selection: $selection)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            .contentShape(Rectangle())
            .onTapGesture { selection = nil }

            Divider()

            Group {
                if let id = selection, let block = layout.block(id), let surface = layout.locate(id)?.surface {
                    BlockInspector(block: block, surface: surface, pools: content.pools, layout: $layout, selection: $selection)
                } else {
                    Palette(layout: $layout, selection: $selection)
                }
            }
            .frame(width: 280)
        }
        .onDeleteCommand {
            if let selection { layout.remove(selection) }
            selection = nil
        }
        .onExitCommand { selection = nil }
    }

    /// The live data, drawn with the layout being edited.
    private var preview: MenuContent {
        var preview = content
        preview.layout = layout
        return preview
    }
}

// MARK: Previews of the surfaces

private struct SectionTitle: View {
    let surface: Surface

    var body: some View {
        Text(surface.title).font(.headline).foregroundStyle(.secondary)
    }
}

/// The menu bar as a strip of chips, one per block, in the order the label joins them.
private struct MenuBarPreview: View {
    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    @Binding var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(surface: .menuBar)
            HStack(spacing: 0) {
                ForEach(Array(layout.menuBar.enumerated()), id: \.element.id) { index, block in
                    DropGap(surface: .menuBar, index: index, axis: .horizontal, layout: $layout, selection: $selection)
                    Selectable(block: block, selection: $selection) {
                        (MenuBarText.text(block, content) ?? Text(BlockInfo.of(block.kind).title).foregroundStyle(.secondary))
                            .monospacedDigit()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                    }
                }
                DropGap(surface: .menuBar, index: layout.menuBar.count, axis: .horizontal, layout: $layout, selection: $selection, grows: true)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(.bar, in: RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: 520)
        }
    }
}

/// A surface drawn like the real thing, with every block selectable and gaps to drop into.
private struct BlockColumn: View {
    let surface: Surface
    let width: CGFloat
    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    @Binding var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(surface: surface)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(layout[surface].enumerated()), id: \.element.id) { index, block in
                    DropGap(surface: surface, index: index, axis: .vertical, layout: $layout, selection: $selection)
                    Selectable(block: block, selection: $selection) {
                        BlockView(block: block, content: content)
                            .padding(6)
                    }
                }
                DropGap(surface: surface, index: layout[surface].count, axis: .vertical, layout: $layout, selection: $selection, grows: layout[surface].isEmpty)
            }
            .padding(8)
            .frame(width: width)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        }
    }
}

/// A block in a preview: click selects it, drag moves it. Its own controls stay inert.
private struct Selectable<Content: View>: View {
    let block: Block
    @Binding var selection: String?
    @ViewBuilder let label: () -> Content
    @State private var hovering = false

    var body: some View {
        let selected = selection == block.id
        label()
            .allowsHitTesting(false)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering && !selected ? Color.primary.opacity(0.05) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0))
            .contentShape(Rectangle())
            .onTapGesture { selection = block.id }
            .onHover { hovering = $0 }
            .draggable(DragItem.block(block.id).text) {
                Label(BlockInfo.of(block.kind).title, systemImage: BlockInfo.of(block.kind).symbol)
                    .padding(6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            }
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityLabel(BlockInfo.of(block.kind).title)
    }
}

/// The space between two blocks. It opens up while something is dragged over it, and takes a
/// moved block or a new one from the palette.
private struct DropGap: View {
    let surface: Surface
    let index: Int
    let axis: Axis
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: String?
    var grows = false
    @State private var targeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size: CGFloat = targeted ? 22 : 6
        ZStack {
            Color.clear
            if targeted {
                Capsule().fill(Color.accentColor)
                    .frame(width: axis == .horizontal ? 3 : nil, height: axis == .vertical ? 3 : nil)
            }
        }
        .frame(width: axis == .horizontal ? size : nil, height: axis == .vertical ? size : nil)
        .frame(maxWidth: grows && axis == .horizontal ? .infinity : nil, maxHeight: grows && axis == .vertical ? 40 : nil)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first.flatMap(DragItem.init) else { return false }
            withAnimation(reduceMotion ? nil : .snappy) {
                switch item {
                case let .block(id): layout.move(id, to: surface, at: index)
                case let .kind(kind): selection = layout.insert(kind, into: surface, at: index) ?? selection
                }
            }
            return true
        } isTargeted: { over in
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { targeted = over }
        }
    }
}

// MARK: The right side

/// Every kind of block, to drag into a surface or add with a click.
private struct Palette: View {
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: String?

    private let kinds: [Block.Kind] = [.outlook, .pace, .perDay, .today, .used, .reset, .chance, .spend, .models, .days, .pastDays, .name, .pools, .gauge, .accounts]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Blocks").font(.headline)
            Text("Drag a block into the menu bar, the menu, or the hover pop-up. Click a block there to change it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(kinds, id: \.self) { kind in
                        PaletteItem(kind: kind, layout: $layout, selection: $selection)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct PaletteItem: View {
    let kind: Block.Kind
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: String?

    var body: some View {
        let info = BlockInfo.of(kind)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: info.symbol)
                .frame(width: 22)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.body.weight(.medium))
                Text(info.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Menu {
                ForEach(Surface.allCases.filter { $0.kinds.contains(kind) }, id: \.self) { surface in
                    Button("Add to \(surface.title.lowercased())") {
                        selection = layout.insert(kind, into: surface, at: layout[surface].count)
                    }
                }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Add \(info.title)")
        }
        .padding(10)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        .draggable(DragItem.kind(kind).text) {
            Label(info.title, systemImage: info.symbol)
                .padding(6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// The selected block's settings: which pool it is about and how wide it is.
private struct BlockInspector: View {
    let block: Block
    let surface: Surface
    let pools: [Pool]
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: String?

    var body: some View {
        let info = BlockInfo.of(block.kind)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(info.title, systemImage: info.symbol).font(.headline)
                Spacer()
                Button("Done") { selection = nil }
                    .keyboardShortcut(.defaultAction)
            }
            Text(info.summary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            if surface.choosesSubject, block.kind != .pools, block.kind != .accounts {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pool").font(.subheadline.weight(.medium))
                    Picker("Pool", selection: binding(\.subject)) {
                        Text("Pool in use").tag(Block.Subject.inUse)
                        ForEach(pools) { pool in
                            Text(pool.name).tag(Block.Subject.pool(pool.id))
                        }
                    }
                    .labelsHidden()
                }
            }
            if info.hasWidths {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Width").font(.subheadline.weight(.medium))
                    Picker("Width", selection: binding(\.width)) {
                        ForEach(Block.Width.allCases, id: \.self) { width in
                            Text(width.title).tag(width)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            Spacer()
            Button(role: .destructive) {
                layout.remove(block.id)
                selection = nil
            } label: {
                Label("Remove from \(surface.title.lowercased())", systemImage: "trash")
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func binding<Value>(_ path: WritableKeyPath<Block, Value>) -> Binding<Value> {
        Binding(
            get: { layout.block(block.id)?[keyPath: path] ?? block[keyPath: path] },
            set: { value in
                guard var current = layout.block(block.id) else { return }
                current[keyPath: path] = value
                layout.update(current)
            }
        )
    }
}
