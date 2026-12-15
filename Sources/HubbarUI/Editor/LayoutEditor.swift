import HubbarCore
import SwiftUI

/// The layout editor: on the left the menu bar, the menu, and the hover pop-up drawn live from
/// real data; on the right, in the window's inspector, the blocks to add, or the selected block's
/// settings.
///
/// Dragging works like arranging icons on a phone: the block lifts and follows the pointer, and
/// the blocks around it slide apart to open the place it will land. A block dragged in from the
/// side is added; a block dragged out onto the side is removed. A click selects a block.
public struct LayoutEditor: View {
    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    let rename: ((Pool, String, String) -> Void)?
    @State private var selection: String?
    @State private var drag: EditorDrag?
    @State private var frames: [String: CGRect] = [:]
    @State private var surfaces: [Surface: CGRect] = [:]
    @State private var canvas: CGRect = .zero
    @State private var origin: CGPoint = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(layout: Binding<HubbarCore.Layout>, content: MenuContent, selection: String? = nil, rename: ((Pool, String, String) -> Void)? = nil) {
        _layout = layout
        self.content = content
        self.rename = rename
        _selection = State(initialValue: selection)
    }

    public var body: some View {
        let shown = drag.map { $0.apply(to: layout) } ?? layout
        let preview = content.with(shown)
        let handle = DragHandle(changed: dragChanged, ended: dragEnded)
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    MenuBarPreview(blocks: shown.menuBar, content: preview, selection: $selection, dragging: drag?.block.id, handle: handle)
                    HStack(alignment: .top, spacing: 32) {
                        BlockColumn(surface: .menu, width: 320, blocks: shown.menu, content: preview, selection: $selection, dragging: drag?.block.id, handle: handle)
                        BlockColumn(surface: .hover, width: 300, blocks: shown.hover, content: preview, selection: $selection, dragging: drag?.block.id, handle: handle)
                    }
                }
                .padding(32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDisabled(drag != nil)
            .contentShape(Rectangle())
            .onTapGesture { selection = nil }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { canvas = $0 }

            Divider()

            Group {
                if let id = selection, let block = layout.block(id), let surface = layout.locate(id)?.surface {
                    BlockInspector(block: block, surface: surface, content: content.with(layout), layout: $layout, selection: $selection, rename: rename)
                } else {
                    BlockPalette(content: content.with(layout), handle: handle, dragging: drag?.kind)
                }
            }
            .frame(width: 340)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, colorScheme)
        }
        .foregroundStyle(.primary)
        .overlay(alignment: .topLeading) {
            if let drag {
                Lifted(drag: drag, content: preview)
                    .offset(x: drag.location.x - drag.grab.x - origin.x, y: drag.location.y - drag.grab.y - origin.y)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
        .onPreferenceChange(BlockFrames.self) { frames = $0 }
        .onPreferenceChange(SurfaceFrames.self) { surfaces = $0 }
        .onDeleteCommand {
            if let selection { layout.remove(selection) }
            selection = nil
        }
        .onExitCommand { selection = nil }
    }

    // MARK: Dragging

    private func dragChanged(_ item: DragItem, _ value: DragGesture.Value, _ frame: CGRect) {
        if drag == nil {
            guard let started = EditorDrag(item: item, layout: layout, start: value.startLocation, frame: frame) else { return }
            drag = started
            selection = nil
        }
        guard var current = drag else { return }
        current.location = value.location
        let target = target(for: current, at: value.location)
        if target != current.target {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.18)) {
                current.target = target
                drag = current
            }
        } else {
            drag = current
        }
    }

    private func dragEnded(_ item: DragItem, _ value: DragGesture.Value, _ frame: CGRect) {
        guard let current = drag else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.12)) {
            if current.target != nil {
                layout = current.apply(to: layout)
                if current.isNew { selection = current.block.id }
            } else if !current.isNew, !canvas.contains(value.location) {
                // Dropped back onto the side: taken out of the layout.
                layout.remove(current.block.id)
            }
            drag = nil
        }
    }

    /// Where the dragged block would land under the pointer: the surface it is over, if that
    /// surface takes its kind, and the place among the blocks there.
    private func target(for drag: EditorDrag, at point: CGPoint) -> EditorDrag.Target? {
        let over = surfaces.first { surface, frame in
            frame.insetBy(dx: -16, dy: surface == .menuBar ? -16 : -8).contains(point)
        }
        guard let (surface, _) = over, surface.kinds.contains(drag.block.kind) else { return nil }
        let others = drag.apply(to: layout)[surface].filter { $0.id != drag.block.id }
        let placed = others.compactMap { block in frames[block.id].map { (id: block.id, frame: $0) } }
        let index = LayoutEditor.insertionIndex(at: point, among: placed, horizontal: surface == .menuBar)
        return .init(surface: surface, index: index)
    }

    /// The place among `blocks` (in order, with where each is drawn) that a block dropped at
    /// `point` takes: before the first block the point comes before. In a row of blocks, the point
    /// comes before a block when it is above it, or level with it and left of its middle; a block
    /// that fills its row is split at its middle height instead.
    static func insertionIndex(at point: CGPoint, among blocks: [(id: String, frame: CGRect)], horizontal: Bool) -> Int {
        let widest = blocks.map(\.frame.width).max() ?? 0
        for (index, block) in blocks.enumerated() {
            let frame = block.frame
            if horizontal {
                if point.x < frame.midX { return index }
            } else if frame.width >= widest * 0.8 {
                if point.y < frame.midY { return index }
            } else if point.y < frame.minY || (point.y <= frame.maxY && point.x < frame.midX) {
                return index
            }
        }
        return blocks.count
    }
}

/// A drag in progress: the block it carries (an existing one being moved, or a new one from the
/// side), where the pointer is, and the place it would land.
struct EditorDrag {
    struct Target: Equatable {
        let surface: Surface
        let index: Int
    }

    let block: Block
    let isNew: Bool
    /// Where on the block the pointer took hold of it, so it stays under the pointer.
    let grab: CGPoint
    let size: CGSize
    var location: CGPoint
    var target: Target?

    var kind: Block.Kind? { isNew ? block.kind : nil }

    init?(item: DragItem, layout: HubbarCore.Layout, start: CGPoint, frame: CGRect) {
        switch item {
        case let .block(id):
            guard let block = layout.block(id) else { return nil }
            self.block = block
            isNew = false
            grab = CGPoint(x: start.x - frame.minX, y: start.y - frame.minY)
            size = frame.size
        case let .kind(kind):
            block = Block(kind: kind, width: .regular)
            isNew = true
            size = CGSize(width: 150, height: min(frame.height, 96))
            grab = CGPoint(x: size.width / 2, y: 20)
        }
        location = start
    }

    /// The layout as it looks with the block lifted: out of its old place, and in its new one when
    /// it is over a place to land. A new block takes the width that surface starts blocks at.
    func apply(to layout: HubbarCore.Layout) -> HubbarCore.Layout {
        var result = layout
        if !isNew { result.remove(block.id) }
        if let target {
            var placed = isNew ? block : (layout.block(block.id) ?? block)
            if isNew { placed.width = target.surface == .menuBar ? .compact : .regular }
            result[target.surface].insert(placed, at: min(max(target.index, 0), result[target.surface].count))
        }
        return result
    }
}

/// What a drag carries: a block being moved, or a new block of a kind from the side.
enum DragItem {
    case block(String)
    case kind(Block.Kind)
}

/// What a draggable piece calls as the pointer moves and lets go, with its own frame.
struct DragHandle {
    let changed: (DragItem, DragGesture.Value, CGRect) -> Void
    let ended: (DragItem, DragGesture.Value, CGRect) -> Void
}

private struct BlockFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct SurfaceFrames: PreferenceKey {
    static let defaultValue: [Surface: CGRect] = [:]
    static func reduce(value: inout [Surface: CGRect], nextValue: () -> [Surface: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

extension MenuContent {
    /// The live data, drawn with another layout.
    func with(_ layout: HubbarCore.Layout) -> MenuContent {
        var content = self
        content.layout = layout
        return content
    }
}

extension View {
    /// Makes this piece draggable: a drag of a few points lifts `item`, a click does not.
    fileprivate func editorDrag(_ item: DragItem, handle: DragHandle) -> some View {
        modifier(EditorDragGesture(item: item, handle: handle))
    }
}

private struct EditorDragGesture: ViewModifier {
    let item: DragItem
    let handle: DragHandle
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .onChanged { handle.changed(item, $0, frame) }
                    .onEnded { handle.ended(item, $0, frame) }
            )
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
    var radius: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .background(.background, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
            .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
    }
}

/// How a block looks in the editor: the real block, or its name when it has nothing to show yet.
private struct BlockFace: View {
    let block: Block
    let surface: Surface
    let content: MenuContent

    var body: some View {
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
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
        } else {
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

/// The menu bar as it will look, one piece per block.
private struct MenuBarPreview: View {
    let blocks: [Block]
    let content: MenuContent
    @Binding var selection: String?
    let dragging: String?
    let handle: DragHandle

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(surface: .menuBar)
            HStack(spacing: 2) {
                ForEach(blocks) { block in
                    Arrangeable(block: block, surface: .menuBar, content: content, selection: $selection, dragging: dragging, handle: handle)
                }
                if blocks.isEmpty {
                    Text("Drag blocks here").font(.callout).foregroundStyle(.tertiary).padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 32)
            .frame(minWidth: 200, alignment: .leading)
            .modifier(PanelStyle(radius: 10))
            .fixedSize()
            .reportFrame(of: .menuBar)
        }
    }
}

/// A surface drawn like the real thing, in the same rows, with every block arrangeable.
private struct BlockColumn: View {
    let surface: Surface
    let width: CGFloat
    let blocks: [Block]
    let content: MenuContent
    @Binding var selection: String?
    let dragging: String?
    let handle: DragHandle

    var body: some View {
        let rows = BlockStack.rows(blocks)
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(surface: surface)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.first?.id) { index, row in
                    if index > 0 { Divider().padding(.horizontal, 8).padding(.vertical, 6) }
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(row) { block in
                            Arrangeable(block: block, surface: surface, content: content, selection: $selection, dragging: dragging, handle: handle)
                        }
                    }
                    // Rows keep their own height, so a taller column beside this one stretches nothing.
                    .fixedSize(horizontal: false, vertical: true)
                }
                if blocks.isEmpty {
                    Text("Drag blocks here").font(.callout).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            .padding(10)
            .frame(width: width)
            .modifier(PanelStyle())
            .reportFrame(of: surface)
        }
    }
}

/// A block in a preview: click selects it, drag moves it. While it is the one being dragged, it
/// stays behind as a faint outline that marks where it will land.
private struct Arrangeable: View {
    let block: Block
    let surface: Surface
    let content: MenuContent
    @Binding var selection: String?
    let dragging: String?
    let handle: DragHandle
    @State private var hovering = false

    var body: some View {
        let selected = selection == block.id
        let lifted = dragging == block.id
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        BlockFace(block: block, surface: surface, content: content)
            .allowsHitTesting(false)
            .opacity(lifted ? 0 : 1)
            .background(shape.fill(lifted ? Color.accentColor.opacity(0.08) : selected ? Color.accentColor.opacity(0.10) : hovering ? Color.primary.opacity(0.04) : .clear))
            .overlay {
                if lifted {
                    shape.strokeBorder(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                } else if selected {
                    shape.strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
            }
            .contentShape(shape)
            .onTapGesture { selection = block.id }
            .onHover { hovering = $0 }
            .editorDrag(.block(block.id), handle: handle)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: BlockFrames.self, value: [block.id: geometry.frame(in: .global)])
                }
            }
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityLabel(BlockInfo.of(block.kind).title)
    }
}

/// The block under the pointer while it is dragged: lifted, a little larger, with a shadow.
private struct Lifted: View {
    let drag: EditorDrag
    let content: MenuContent

    var body: some View {
        let surface = drag.target?.surface ?? (drag.isNew ? .menu : content.layout.locate(drag.block.id)?.surface ?? .menu)
        var block = drag.block
        if drag.isNew { block.width = surface == .menuBar ? .compact : .regular }
        return BlockFace(block: block, surface: surface, content: content)
            .frame(width: surface == .menuBar ? nil : drag.size.width, alignment: .leading)
            .fixedSize(horizontal: surface == .menuBar, vertical: true)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.22), radius: 18, y: 10)
            .scaleEffect(1.04)
            .opacity(drag.target == nil && !drag.isNew ? 0.75 : 1)
    }
}

extension View {
    fileprivate func reportFrame(of surface: Surface) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: SurfaceFrames.self, value: [surface: geometry.frame(in: .global)])
            }
        }
    }
}

// MARK: The right side

/// Every kind of block as a tile that shows the block itself, drawn from live data. Drag one into
/// the menu bar, the menu, or the pop-up to add it. What each one shows is in its tooltip.
private struct BlockPalette: View {
    let content: MenuContent
    let handle: DragHandle
    let dragging: Block.Kind?

    private let kinds: [Block.Kind] = [.outlook, .pace, .perDay, .today, .used, .reset, .chance, .spend, .models, .days, .pastDays, .name, .gauge, .pools, .accounts]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Blocks").font(.headline)
                Text("Drag a block into the menu bar, the menu, or the pop-up. Drag one back here to remove it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(kinds.filter { !BlockView.takesRow($0) }, id: \.self) { kind in
                        PaletteTile(kind: kind, content: content, handle: handle, lifted: dragging == kind)
                    }
                }
                VStack(spacing: 10) {
                    ForEach(kinds.filter(BlockView.takesRow), id: \.self) { kind in
                        PaletteTile(kind: kind, content: content, handle: handle, lifted: dragging == kind)
                    }
                }
                .padding(.top, 10)
            }
            .padding(16)
        }
        .scrollIndicators(.never)
        .scrollDisabled(dragging != nil)
    }
}

private struct PaletteTile: View {
    let kind: Block.Kind
    let content: MenuContent
    let handle: DragHandle
    let lifted: Bool
    @State private var hovering = false

    var body: some View {
        let info = BlockInfo.of(kind)
        let sample = Block(id: "palette-\(kind.rawValue)", kind: kind, width: .regular)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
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
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(hovering ? 0.16 : 0.08)))
        .shadow(color: .black.opacity(hovering ? 0.10 : 0.04), radius: hovering ? 8 : 3, y: hovering ? 3 : 1)
        .scaleEffect(hovering && !lifted ? 1.02 : 1)
        .opacity(lifted ? 0.4 : 1)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .contentShape(shape)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
        }
        .help("\(info.title): \(info.summary)")
        .editorDrag(.kind(kind), handle: handle)
        .accessibilityLabel("\(info.title) block")
    }
}

/// The selected block's settings, each shown the way it will look: the block large on its
/// surface, then every choice as a tile drawn from live data, so picking one is seeing it.
/// The inspector for one block, at its full length and the editor's column width, so a still
/// shows every setting at once.
public struct InspectorStill: View {
    @State private var layout: HubbarCore.Layout
    let block: Block
    let surface: Surface
    let content: MenuContent

    public init(block: Block, on surface: Surface, content: MenuContent) {
        var layout = content.layout
        if layout.block(block.id) == nil { layout[surface].insert(block, at: 0) }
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

struct BlockInspector: View {
    let block: Block
    let surface: Surface
    let content: MenuContent
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: String?
    let rename: ((Pool, String, String) -> Void)?
    var reorderPools: (([String]) -> Void)?
    var reorderAccounts: (([String]) -> Void)?

    var body: some View {
        ScrollView { form }
            .scrollIndicators(.never)
            .animation(.snappy(duration: 0.25), value: layout.block(block.id) ?? block)
    }

    /// Everything the inspector shows, top to bottom, without the scrolling.
    @ViewBuilder
    var form: some View {
        let current = layout.block(block.id) ?? block
        let info = BlockInfo.of(block.kind)
        let settings = offered(BlockSettings.of(block.kind, on: surface), for: current)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 14) {
                    Hero(block: current, surface: surface, content: content)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(info.title).font(.title3.weight(.semibold))
                        Text(info.summary).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if [.machineCPU, .machineMemory, .machineNetwork, .machineProcesses].contains(block.kind), !content.machines.isEmpty {
                    InspectorSection("Machine") {
                        RowGroup(rows: content.machines) { machine in
                            Button {
                                update { $0.subject = .machine(machine.id) }
                            } label: {
                                HStack {
                                    Text(machine.name)
                                    Spacer()
                                    if current.subject == .machine(machine.id) {
                                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if [.creditBalance, .creditBurn, .creditBreakdown].contains(block.kind), !content.credits.isEmpty {
                    InspectorSection("Cloud Credits") {
                        RowGroup(rows: content.credits) { credit in
                            Button {
                                update { $0.subject = .creditAccount(credit.sourceID) }
                            } label: {
                                HStack {
                                    Text(credit.name)
                                    Spacer()
                                    if current.subject == .creditAccount(credit.sourceID) {
                                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if surface.choosesSubject, ![.pools, .accounts, .machines, .credits].contains(block.kind) {
                    // Following the pool in use and keeping to one pool are different kinds of
                    // choice, so they are two tiles; which pool comes after, only for the second.
                    InspectorSection("About") {
                        let follows = current.subject == .inUse
                        Gallery(columns: 2) {
                            ChoiceTile(label: "Budget in use", selected: follows) {
                                SubjectFace(symbol: "arrow.triangle.2.circlepath", detail: content.pool(.inUse).map { "now \($0.name)" } ?? "follows the hub")
                            } action: {
                                update { $0.subject = .inUse }
                            }
                            ChoiceTile(label: "One budget", selected: !follows) {
                                SubjectFace(symbol: "pin", detail: follows ? "always the same" : content.pool(current.subject)?.name ?? "choose one")
                            } action: {
                                guard follows, let pool = content.budgetRow(.inUse) ?? content.budgetRows.first else { return }
                                update { $0.subject = .pool(pool.id) }
                            }
                        }
                        if !follows {
                            RowGroup(rows: content.budgetRows) { pool in
                                PoolChoiceRow(pool: pool, selected: content.budgetRow(current.subject)?.id == pool.id) {
                                    update { $0.subject = .pool(pool.id) }
                                }
                            }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }

                if [.pools, .accounts, .machines, .credits].contains(block.kind), !layout.hoverPanels.isEmpty {
                    let choices: [(id: String, name: String)] = [("", "Menu default")] + layout.hoverPanels.map { ($0.id, $0.name) }
                    let selectedHover = current.options["hoverPanel"] ?? ""
                    InspectorSection("Hover Submenu") {
                        RowGroup(rows: choices) { item in
                            Button {
                                update { $0.options["hoverPanel"] = item.id.isEmpty ? nil : item.id }
                            } label: {
                                HStack {
                                    Text(item.name).foregroundStyle(.primary)
                                    Spacer()
                                    if selectedHover == item.id {
                                        Image(systemName: "checkmark").font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                ForEach(settings.filter { !$0.isSwitch && $0.key != .number && $0.key != .word }) { setting in
                    InspectorSection(setting.title) {
                        Gallery(columns: columns(for: setting)) {
                            ForEach(setting.choices, id: \.self) { choice in
                                ChoiceTile(label: choice.label, selected: current.choice(setting.key, on: surface) == choice.value) {
                                    if setting.key == .look {
                                        lookPreview(choice.value)
                                    } else if setting.key == .count, surface != .menuBar {
                                        countPreview(choice.value)
                                    } else if setting.key == .window {
                                        windowPreview(choice.value)
                                    } else if setting.key == .answer, let pool = content.pool(.inUse) {
                                        Text(verbatim: PoolsBlock.answer(pool, content, choice.value))
                                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                    } else {
                                        preview(with: [setting.key: choice.value])
                                    }
                                } action: {
                                    update { $0.options[setting.key.rawValue] = choice.value }
                                }
                            }
                        }
                    }
                }

                // In the menu bar the number and its word read as one choice of how much text
                // goes with the shape.
                if settings.contains(where: { $0.key == .number }) {
                    InspectorSection("Text") {
                        // One per row: a number with its word needs the whole width. Without a
                        // shape there is nothing to show alone.
                        let shapeless = current.look(on: surface) == .none
                        Gallery(columns: 1) {
                            ForEach(TextChoice.allCases.filter { !(shapeless && $0 == .shape) }, id: \.self) { text in
                                ChoiceTile(label: text.title, selected: TextChoice(current, surface) == text) {
                                    preview(with: [.number: text.number, .word: text.word])
                                } action: {
                                    update {
                                        $0.options[BlockSetting.Key.number.rawValue] = text.number
                                        $0.options[BlockSetting.Key.word.rawValue] = text.word
                                    }
                                }
                            }
                        }
                    }
                }

                if info.hasWidths, surface != .menuBar {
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

                let switches = settings.filter(\.isSwitch).filter { $0.key != .number && $0.key != .word }
                if !switches.isEmpty {
                    InspectorSection("Details") {
                        RowGroup(rows: switches) { setting in
                            // The label on the left and the switch at the far right, like System Settings.
                            HStack {
                                Text(setting.title)
                                Spacer(minLength: 12)
                                Toggle(setting.title, isOn: Binding(
                                    get: { current.isOn(setting.key, on: surface) },
                                    set: { on in update { $0.options[setting.key.rawValue] = on ? "on" : "off" } }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            }
                        }
                    }
                }

                if let reorderPools, block.kind == .pools, content.budgetRows.count > 1 {
                    OrderListSection(
                        title: "Budget order",
                        note: "Applies everywhere budgets are listed.",
                        entries: content.budgetRows.map { ReorderEntry(id: $0.id, title: $0.name, detail: $0.short) },
                        onReorder: reorderPools,
                        onReset: { reorderPools([]) }
                    )
                }

                if let reorderAccounts, block.kind == .accounts, content.accounts.count > 1 {
                    OrderListSection(
                        title: "Account order",
                        note: "Keeps accounts in your preferred order instead of sorting by activity.",
                        entries: content.accounts.map { ReorderEntry(id: $0.id.rawValue, title: $0.shortName, detail: content.plans[$0.id]) },
                        onReorder: reorderAccounts,
                        onReset: { reorderAccounts([]) }
                    )
                }

                if let rename, !named.isEmpty {
                    InspectorSection(named.count == 1 ? "Budget name" : "Budget names", note: "The short name stands in where room is tight, like the menu bar.") {
                        RowGroup(rows: named) { pool in
                            PoolNameRow(pool: pool, rename: rename).id("\(pool.id)/\(pool.name)/\(pool.short)")
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            removeButton
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
        }
    }

    /// The settings with every choice that would draw the same as a shorter one left out, and a
    /// setting left with one choice dropped. Days ahead stop at the reset, so two weeks shows
    /// nothing more than one when the reset is within a week.
    private func offered(_ settings: [BlockSetting], for block: Block) -> [BlockSetting] {
        guard block.kind == .days else { return settings }
        let ahead = content.pool(block.subject).flatMap { content.outlooks[$0.id]?.days.count } ?? 0
        return settings.compactMap { setting in
            guard setting.key == .days else { return setting }
            let choices = setting.choices.filter { (Int($0.value) ?? 0) <= max(ahead, 7) }
            return choices.count > 1 ? BlockSetting(key: setting.key, title: setting.title, choices: choices, fallback: setting.fallback) : nil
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

    /// A count shown by the number it reads, as the block would say it.
    @ViewBuilder
    private func countPreview(_ value: String) -> some View {
        var shown = layout.block(block.id) ?? block
        let _ = shown.options[BlockSetting.Key.count.rawValue] = value
        if let reading = BlockView.reading(shown, content) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: reading.value)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(reading.tone.text)
                if let unit = reading.unit {
                    Text(verbatim: unit).font(.callout).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }

    /// Compact preview of a `WindowSelection` choice so `Limit` tiles always fit cleanly inside
    /// a two-column inspector gallery without widening the sidebar.
    @ViewBuilder
    private func windowPreview(_ value: String) -> some View {
        let sel = WindowSelection(rawValue: value) ?? .weekly
        let samplePool = content.pool(block.subject)
            ?? content.pools.first(where: { content.windows(for: $0).count > 1 })
            ?? content.pools.first
        let windows = samplePool.map { content.windows(for: $0, selection: sel) } ?? []
        let down = (layout.block(block.id) ?? block).countsDown(on: surface)
        if windows.isEmpty {
            Text(sel.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(windows.prefix(2)) { win in
                    let pct = (down ? 100 - win.usedPercent : win.usedPercent).percent
                    let color = win.usedPercent >= 100 ? Palette.out : win.usedPercent >= 80 ? Palette.tight : Palette.used
                    HStack(spacing: 6) {
                        Text(win.length.shortLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, alignment: .leading)
                        Meter(value: (down ? 100 - win.usedPercent : win.usedPercent) / 100, color: color, height: 4)
                        Text(verbatim: pct)
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .frame(width: 30, alignment: .trailing)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Two tiles a row; a wide block's whole preview gets a row of its own.
    private func columns(for setting: BlockSetting) -> Int {
        if surface == .menuBar || setting.key == .look || setting.key == .count || setting.key == .window { return 2 }
        if setting.key == .answer { return 3 }
        let current = layout.block(block.id) ?? block
        return current.width == .wide || BlockView.takesRow(block.kind) ? 1 : 2
    }

    /// The block as it would look with these options, for a choice's tile.
    private func preview(with options: [BlockSetting.Key: String]) -> some View {
        var shown = layout.block(block.id) ?? block
        for (key, value) in options { shown.options[key.rawValue] = value }
        return TilePreview(block: shown, surface: surface, content: content)
    }

    /// A look shown by its graph alone, larger, so the tiles differ only where the looks do. A
    /// look without a graph shows the number alone; one the block draws itself (the day curve,
    /// the columns) shows the block.
    @ViewBuilder
    private func lookPreview(_ value: String) -> some View {
        var shown = layout.block(block.id) ?? block
        let _ = shown.options[BlockSetting.Key.look.rawValue] = value
        let look = Look(rawValue: value) ?? .none
        if block.kind == .pools {
            // A list shows its look as the shapes of its first rows, without the words.
            VStack(alignment: .leading, spacing: 7) {
                ForEach(content.budgetRows.prefix(3)) { PoolShape(pool: $0, content: content, look: look) }
            }
        } else if block.kind == .accounts {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(content.accounts.prefix(3)) { account in
                    HStack(spacing: 6) {
                        ForEach(content.quotas[account.id] ?? [], id: \.length) { WindowRing(window: $0, now: content.now, look: look) }
                    }
                }
            }
        } else if surface != .menuBar, let figure = BlockView.figure(shown, content) {
            FigureView(figure: figure.withoutLabels, height: 40)
                .frame(maxWidth: .infinity, maxHeight: 64)
                .allowsHitTesting(false)
        } else if surface != .menuBar, value == Look.none.rawValue, let reading = BlockView.reading(shown, content) {
            Text(verbatim: reading.value)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(reading.tone.text)
                .monospacedDigit()
        } else {
            TilePreview(block: shown, surface: surface, content: content)
        }
    }

    private func update(_ change: (inout Block) -> Void) {
        guard var current = layout.block(block.id) else { return }
        change(&current)
        layout.update(current)
    }

    /// The budgets whose names this block shows.
    private var named: [Pool] {
        if block.kind == .pools || block.kind == .accounts { return content.budgetRows }
        return content.pool(block.subject).map { [$0] } ?? []
    }

}
