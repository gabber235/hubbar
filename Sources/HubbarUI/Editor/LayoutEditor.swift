import HubbarCore
import SwiftUI

/// The layout editor: on the left the menu bar, the menu, and the hover pop-up drawn live from
/// real data; on the right the blocks to add, each drawn as it will look, or the selected block's
/// settings. Blocks are dragged in, dragged around between gaps, and clicked to select.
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
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                MenuBarPreview(layout: $layout, content: preview, selection: $selection)
                HStack(alignment: .top, spacing: 28) {
                    BlockColumn(surface: .menu, width: 320, layout: $layout, content: preview, selection: $selection)
                    BlockColumn(surface: .hover, width: 300, layout: $layout, content: preview, selection: $selection)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture { selection = nil }
        // The blocks to add, or the selected block's settings, in the window's inspector column, so
        // the window's toolbar runs over it the way it does in other Mac apps.
        .inspector(isPresented: .constant(true)) {
            Group {
                if let id = selection, let block = layout.block(id), let surface = layout.locate(id)?.surface {
                    BlockInspector(block: block, surface: surface, content: preview, layout: $layout, selection: $selection)
                } else {
                    BlockPalette(content: preview, layout: $layout, selection: $selection)
                }
            }
            .inspectorColumnWidth(300)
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
        Text(surface.title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
    }
}

/// A surface drawn as a floating panel, the way it appears over the desktop.
private struct PanelStyle: ViewModifier {
    var radius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }
}

/// The menu bar as it will look, one selectable piece per block.
private struct MenuBarPreview: View {
    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    @Binding var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(surface: .menuBar)
            HStack(spacing: 0) {
                ForEach(Array(layout.menuBar.enumerated()), id: \.element.id) { index, block in
                    DropGap(surface: .menuBar, index: index, axis: .horizontal, layout: $layout, selection: $selection)
                    Selectable(block: block, selection: $selection) {
                        Group {
                            if MenuBarItem.shows(block, content) {
                                MenuBarItem(block: block, content: content)
                            } else {
                                Text(BlockInfo.of(block.kind).title).foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                    }
                }
                DropGap(surface: .menuBar, index: layout.menuBar.count, axis: .horizontal, layout: $layout, selection: $selection, grows: true)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .modifier(PanelStyle(radius: 8))
            .fixedSize(horizontal: true, vertical: false)
            .frame(minWidth: 200, alignment: .leading)
        }
    }
}

/// A surface drawn like the real thing, in the same rows, with every block selectable and gaps to
/// drop into: above each row, and between the blocks that share one.
private struct BlockColumn: View {
    let surface: Surface
    let width: CGFloat
    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    @Binding var selection: String?

    var body: some View {
        let blocks = layout[surface]
        let rows = BlockStack.rows(blocks)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(surface: surface)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.first?.id) { rowIndex, row in
                    let start = blocks.firstIndex { $0.id == row.first?.id } ?? 0
                    if rowIndex > 0 { Divider().padding(.horizontal, 8) }
                    DropGap(surface: surface, index: start, axis: .vertical, layout: $layout, selection: $selection)
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.element.id) { offset, block in
                            if offset > 0 {
                                DropGap(surface: surface, index: start + offset, axis: .horizontal, layout: $layout, selection: $selection)
                            }
                            Selectable(block: block, selection: $selection) {
                                Group {
                                    if BlockView.shows(block, content) {
                                        BlockView(block: block, content: content)
                                    } else {
                                        Label(BlockInfo.of(block.kind).title, systemImage: BlockInfo.of(block.kind).symbol)
                                            .foregroundStyle(.secondary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .padding(8)
                            }
                        }
                    }
                    // Rows keep their own height; otherwise the gaps between blocks soak up any
                    // height the taller column next to this one leaves over.
                    .fixedSize(horizontal: false, vertical: true)
                }
                DropGap(surface: surface, index: blocks.count, axis: .vertical, layout: $layout, selection: $selection, grows: blocks.isEmpty)
            }
            .padding(10)
            .frame(width: width)
            .modifier(PanelStyle())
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
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.accentColor.opacity(0.10) : hovering ? Color.primary.opacity(0.04) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: selected ? 1.5 : 0))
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

/// Every kind of block as a tile that shows the block itself, drawn from live data: drag it into
/// place, or click it to add it. What each one shows is in its tooltip.
private struct BlockPalette: View {
    let content: MenuContent
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: String?

    private let kinds: [Block.Kind] = [.outlook, .pace, .perDay, .today, .used, .reset, .chance, .spend, .models, .days, .pastDays, .name, .gauge, .pools, .accounts]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Blocks").font(.headline)
            Text("Drag a block into place, or click it to add it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 10)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(kinds.filter { !BlockView.takesRow($0) }, id: \.self) { kind in
                        PaletteItem(kind: kind, content: content, layout: $layout, selection: $selection)
                    }
                }
                VStack(spacing: 10) {
                    ForEach(kinds.filter(BlockView.takesRow), id: \.self) { kind in
                        PaletteItem(kind: kind, content: content, layout: $layout, selection: $selection)
                    }
                }
                .padding(.top, 10)
            }
            .scrollIndicators(.never)
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct PaletteItem: View {
    let kind: Block.Kind
    let content: MenuContent
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: String?
    @State private var hovering = false

    var body: some View {
        let info = BlockInfo.of(kind)
        let sample = Block(id: "palette-\(kind.rawValue)", kind: kind, width: .regular)
        Menu {
            ForEach(Surface.allCases.filter { $0.kinds.contains(kind) }, id: \.self) { surface in
                Button("Add to \(surface.title.lowercased())") {
                    selection = layout.insert(kind, into: surface, at: layout[surface].count)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(info.title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Group {
                    if BlockView.shows(sample, content) {
                        BlockView(block: sample, content: content)
                            .environment(\.blockTitleHidden, true)
                    } else {
                        Image(systemName: info.symbol).font(.title3).foregroundStyle(Palette.used)
                    }
                }
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, maxHeight: BlockView.takesRow(kind) ? 64 : 58, alignment: .topLeading)
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hovering ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { hovering = $0 }
        .help("\(info.title): \(info.summary)")
        .draggable(DragItem.kind(kind).text) {
            Label(info.title, systemImage: info.symbol)
                .padding(6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
        .accessibilityLabel("Add \(info.title)")
    }
}

/// The selected block's settings: how it looks now, which pool it is about, and how wide it is.
private struct BlockInspector: View {
    let block: Block
    let surface: Surface
    let content: MenuContent
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: String?

    var body: some View {
        let info = BlockInfo.of(block.kind)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(info.title).font(.headline)
                Spacer()
                Button("Done") { selection = nil }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            Form {
                Section {
                    Group {
                        if surface == .menuBar {
                            MenuBarItem(block: block, content: content)
                                .font(.system(size: 13, weight: .medium))
                                .monospacedDigit()
                        } else if BlockView.shows(block, content) {
                            BlockView(block: block, content: content)
                        }
                    }
                    .allowsHitTesting(false)
                    .padding(.vertical, 4)
                } footer: {
                    Text(info.summary)
                }

                if surface.choosesSubject, block.kind != .pools, block.kind != .accounts {
                    Picker("Pool", selection: binding(\.subject)) {
                        Text("Pool in use").tag(Block.Subject.inUse)
                        ForEach(content.pools) { pool in
                            Text(pool.name).tag(Block.Subject.pool(pool.id))
                        }
                    }
                }
                if info.hasWidths {
                    Picker("Width", selection: binding(\.width)) {
                        ForEach(Block.Width.allCases, id: \.self) { width in
                            Text(width.title).tag(width)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Button("Remove from \(surface.title.lowercased())", role: .destructive) {
                        layout.remove(block.id)
                        selection = nil
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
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
