import HubbarCore
import SwiftUI

/// The edits a menu card on the canvas asks the studio to make.
struct MenuCardEdits {
    let addColumn: () -> Void
    let removeColumn: (String) -> Void
    let moveColumn: (String, Int) -> Void
    let togglePresentation: () -> Void
    /// Opens the block library for one spot in a column, placed at a point in the root space.
    let openLibrary: (StudioBlockDrag.DropTarget, CGPoint) -> Void
}

/// Where each menu's ghost column sits in the root space, by menu bar item id, so a block dropped
/// there makes a new column.
struct StudioGhostFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// A menu bar item on the studio canvas: its menu bar strip and its menu's columns or pages,
/// edited in place. The ghost column at the end adds a column, each column's menu moves or removes
/// it, and the column last clicked shows plus lines that open the block library at that spot.
struct MenuItemCanvasCard: View {
    let entry: MenuBarEntry
    let content: MenuContent
    let pick: StudioPick
    let click: (StudioSelection) -> Void
    @Binding var activeTarget: SurfaceTarget?
    let drag: StudioBlockDrag?
    let highlightedTarget: SurfaceTarget?
    /// Whether a dragged block is over this card's ghost column.
    let ghostHot: Bool
    let dragCallbacks: StudioDragCallbacks
    let rootSpace: String
    let portY: CGFloat
    let edit: MenuCardEdits
    let wire: WirePort

    @State private var activePage = 0
    /// The column whose menu is open.
    @State var columnMenu: String?

    nonisolated static let ghostWidth: CGFloat = 44
    /// The width the ghost column adds to a card in columns mode, with its gap.
    nonisolated static let ghostSpace: CGFloat = ghostWidth + 12

    var body: some View {
        let clampedPage = min(max(activePage, 0), max(0, entry.columns.count - 1))
        let displayedCols: [(offset: Int, element: MenuColumn)] = if entry.presentation == .pages, !entry.columns.isEmpty {
            [(clampedPage, entry.columns[clampedPage])]
        } else {
            Array(entry.columns.enumerated())
        }
        let ghost = entry.presentation == .columns
        let columnsWidth = displayedCols.reduce(0.0) { $0 + max(240, $1.element.width) } + Double(max(0, displayedCols.count - 1)) * 12
        let innerWidth = CGFloat(columnsWidth) + (ghost ? Self.ghostSpace : 0)

        VStack(alignment: .leading, spacing: 12) {
            CardHeader(.symbol("menubar.rectangle"), entry.name, open: select) {
                // With one column there is nothing to lay out yet.
                if entry.columns.count > 1 || !ghost {
                    Segments("Show its columns", selection: Binding(
                        get: { entry.presentation },
                        set: { if $0 != entry.presentation { edit.togglePresentation() } }
                    ), fills: false, [(.columns, "Columns"), (.pages, "Pages")])
                }
            }

            menuBarStrip

            if entry.presentation == .pages {
                pageTabs(clampedPage)
            }

            HStack(alignment: .top, spacing: 12) {
                ForEach(displayedCols, id: \.element.id) { index, column in
                    columnView(index, column)
                        .findable("column:\(index)")
                        .zIndex(columnMenu == column.id ? 1 : 0)
                }
                if ghost { ghostColumn }
            }
            // Every column is as tall as the tallest, so an empty one is a place to fill.
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: innerWidth + 28, alignment: .leading)
        .cardFace(selected: pick.contains(.menuItem(entry.id)))
        .ports(in: Palette.used, out: Palette.series(3), at: portY, wire)
        .onTapGesture(perform: select)
        .onChange(of: pick.lead) {
            // A picked block shows, also when it is on another page.
            if entry.presentation == .pages, case let .block(id)? = pick.lead,
               let page = entry.columns.firstIndex(where: { $0.blocks.contains { $0.id == id } }) { activePage = page }
        }
    }

    private func select() {
        columnMenu = nil
        click(.menuItem(entry.id))
    }

    // MARK: Menu bar strip

    private var menuBarStrip: some View {
        let target = SurfaceTarget.menuBar(itemID: entry.id)
        return HStack(spacing: 4) {
            ForEach(entry.menuBar) { block in
                chip(block, in: target)
            }
            if entry.menuBar.isEmpty {
                AddToStrip(rootSpace: rootSpace) { point in
                    edit.openLibrary(StudioBlockDrag.DropTarget(target: target, index: 0), point)
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 34)
        .frame(minWidth: 200, alignment: .leading)
        .dropWell(hot: highlightedTarget == target, active: activeTarget == target)
        .reportTargetFrame(target, in: rootSpace)
        .onTapGesture {
            activeTarget = target
            click(.menuItem(entry.id))
        }
    }

    // MARK: Pages

    private func pageTabs(_ current: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(entry.columns.enumerated()), id: \.element.id) { index, column in
                Button {
                    activePage = index
                    activeTarget = .column(itemID: entry.id, columnID: column.id)
                } label: {
                    Text(column.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Page \(index + 1)")
                        .font(Scale.small.weight(index == current ? .semibold : .regular))
                        .foregroundStyle(index == current ? Color.primary : Palette.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(index == current ? AnyShapeStyle(Ground.tint) : AnyShapeStyle(.clear)))
                }
                .buttonStyle(.bare)
            }
            Button {
                edit.addColumn()
                activePage = entry.columns.count
            } label: {
                Label("Page", systemImage: "plus")
            }
            .buttonStyle(.studio(.quiet))
            .foregroundStyle(Palette.caption)
            .help("Add a page")
        }
    }

    // MARK: Columns

    /// How far a column's title stands above the ground its blocks lie on.
    static let columnTitle: CGFloat = columnButton + columnGap
    private static let columnButton: CGFloat = 20
    private static let columnGap: CGFloat = 6

    private func columnView(_ index: Int, _ column: MenuColumn) -> some View {
        let target = SurfaceTarget.column(itemID: entry.id, columnID: column.id)
        let dropHover = highlightedTarget == target
        let active = activeTarget == target
        let rows = BlockStack.rows(column.blocks)
        let rowStarts = rows.indices.map { rows[..<$0].reduce(0) { $0 + $1.count } }

        return VStack(alignment: .leading, spacing: Self.columnGap) {
            columnHeader(index, column)
                // Above the column's blocks, so its open menu covers them.
                .zIndex(1)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.first?.id) { rowIndex, row in
                    // A row holding only the block being dragged away draws nothing, so no line before it.
                    if rowIndex > 0, row.map(\.id) != [drag?.heldID] {
                        if active {
                            plusLine(at: rowStarts[rowIndex], in: target)
                        } else {
                            Divider().padding(.vertical, 6)
                        }
                    }
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(row) { block in
                            chip(block, in: target)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if column.blocks.isEmpty {
                    EmptySurface(rootSpace: rootSpace) { point in
                        columnMenu = nil
                        activeTarget = target
                        edit.openLibrary(StudioBlockDrag.DropTarget(target: target, index: 0), point)
                    }
                } else if active {
                    plusLine(at: column.blocks.count, in: target)
                }
            }
            .padding(10)
            .frame(width: CGFloat(max(240, column.width)))
            .frame(maxHeight: .infinity, alignment: .top)
            .dropWell(hot: dropHover, active: active)
            .reportTargetFrame(target, in: rootSpace)
            .onTapGesture {
                columnMenu = nil
                activeTarget = target
                click(.menuItem(entry.id))
            }
        }
    }

    private func columnHeader(_ index: Int, _ column: MenuColumn) -> some View {
        HStack(spacing: 6) {
            if entry.columns.count > 1 || column.title?.isEmpty == false {
                CutText(column.shownTitle(at: index)).font(Scale.body.weight(.semibold))
            }
            if let topic = topicLabel(column.topic) {
                Text(topic).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1)
            }
            Spacer(minLength: 4)
            IconButton("ellipsis", "Move or remove this column", size: Self.columnButton) {
                columnMenu = columnMenu == column.id ? nil : column.id
            }
        }
        .overlay(alignment: .topTrailing) {
            if columnMenu == column.id {
                columnMenuView(index, column)
                    .offset(y: 24)
            }
        }
    }

    /// The column's menu, drawn on the canvas so it moves and zooms with the card.
    private func columnMenuView(_ index: Int, _ column: MenuColumn) -> some View {
        let last = entry.columns.count - 1
        return VStack(alignment: .leading, spacing: 2) {
            menuRow("Move left", "arrow.left", enabled: index > 0) { edit.moveColumn(column.id, -1) }
            menuRow("Move right", "arrow.right", enabled: index < last) { edit.moveColumn(column.id, 1) }
            Divider().padding(.vertical, 2)
            menuRow("Remove column", "trash", enabled: last > 0, destructive: true) { edit.removeColumn(column.id) }
        }
        .padding(5)
        .frame(width: 168)
        .studioPanel(corner: Corner.group)
    }

    private func menuRow(_ title: String, _ symbol: String, enabled: Bool, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            columnMenu = nil
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 16)
                Text(title)
                Spacer(minLength: 0)
            }
            .foregroundStyle(destructive ? Palette.out : Color.primary)
        }
        .buttonStyle(.studio(.quiet, fills: true))
        .disabled(!enabled)
    }

    /// A thin line between blocks with a plus at its start: a click opens the block library to
    /// add a block at that spot.
    private func plusLine(at index: Int, in target: SurfaceTarget) -> some View {
        StudioPlusLine(rootSpace: rootSpace) { point in
            edit.openLibrary(StudioBlockDrag.DropTarget(target: target, index: index), point)
        }
    }

    /// The slim column at the end that becomes one: with a click, or with a block dropped on it.
    private var ghostColumn: some View {
        GhostColumn(hot: ghostHot)
        .frame(width: Self.ghostWidth)
        .frame(minHeight: 120, maxHeight: .infinity)
        // Beside the columns, not beside their names.
        .padding(.top, 26)
        .contentShape(Rectangle())
        .onTapGesture {
            columnMenu = nil
            edit.addColumn()
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: StudioGhostFramesKey.self, value: [entry.id: geometry.frame(in: .named(rootSpace))])
            }
        }
        .help("Add a column, or drop a block here to make one")
        .accessibilityElement()
        .accessibilityLabel("Add a column")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ghost-column")
    }

    private func chip(_ block: Block, in target: SurfaceTarget) -> some View {
        StudioBlockChip(
            block: block,
            target: target,
            content: content,
            selected: pick.contains(.block(block.id)),
            lifted: drag?.previewID == block.id,
            held: drag?.heldID == block.id,
            rootSpace: rootSpace,
            dragCallbacks: dragCallbacks
        ) {
            columnMenu = nil
            click(.block(block.id))
            activeTarget = target
        }
        .findable("block:\(block.id)")
        .picked(pick.contains(.block(block.id)))
    }

    /// What a column is about, beside its title: one budget, machine or credit account, or a mix.
    /// Blocks that follow the account in use name nothing, since that changes.
    private func topicLabel(_ topic: MenuColumn.Topic?) -> String? {
        switch topic {
        case let .one(subject)?:
            guard case let .one(_, id) = subject else { return nil }
            return content.entities(subject).first?.name ?? id
        case .mixed?: return "Mixed"
        case nil: return nil
        }
    }
}

private struct GhostColumn: View {
    let hot: Bool
    @State private var hovering = false

    var body: some View {
        let shape = Corner.shape(Corner.group)
        let lit = hot || hovering
        shape
            .fill(hot ? Color.accentColor.opacity(0.14) : Color.primary.opacity(hovering ? 0.06 : 0))
            .overlay(shape.strokeBorder(lit ? Color.accentColor : Ground.control, style: StrokeStyle(lineWidth: lit ? 2 : 1, dash: [5, 4])))
            .overlay { Image(systemName: "plus").font(.system(size: 17, weight: .medium)).foregroundStyle(lit ? Color.accentColor : Palette.caption) }
            .onHover { hovering = $0 }
    }
}

/// The one thing in an empty menu bar strip: a button that adds its first block.
private struct AddToStrip: View {
    let rootSpace: String
    let add: (CGPoint) -> Void
    @State private var frame = CGRect.zero

    var body: some View {
        Button { add(CGPoint(x: frame.minX, y: frame.maxY)) } label: { Label("Add to the menu bar", systemImage: "plus") }
            .buttonStyle(.studio(.quiet))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(rootSpace)) } action: { frame = $0 }
    }
}

/// The plus line between blocks in the column being edited.
struct StudioPlusLine: View {
    let rootSpace: String
    /// Called with the line's bottom left in the root space.
    let open: (CGPoint) -> Void

    @State private var hovered = false
    @State private var frame: CGRect = .zero

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.accentColor)
            Capsule()
                .fill(Color.accentColor.opacity(hovered ? 1 : 0.3))
                .frame(height: hovered ? 2 : 1)
        }
        .frame(height: 14)
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(rootSpace)) } action: { frame = $0 }
        .onTapGesture { open(CGPoint(x: frame.minX, y: frame.maxY)) }
        .help("Add a block here")
        .accessibilityElement()
        .accessibilityLabel("Add a block here")
        .accessibilityAddTraits(.isButton)
    }
}
