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
    @Binding var selection: StudioSelection?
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

    nonisolated static let ghostWidth: CGFloat = 180
    /// The width the ghost column adds to a card in columns mode, with its gap.
    nonisolated static let ghostSpace: CGFloat = ghostWidth + 12

    var body: some View {
        let selected = selection == .menuItem(entry.id)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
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
            HStack(spacing: 8) {
                Image(systemName: "menubar.rectangle").foregroundStyle(.secondary)
                Text(entry.name).font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: edit.togglePresentation) {
                    Label(entry.presentation == .columns ? "Columns" : "Swipe Pages", systemImage: entry.presentation == .columns ? "rectangle.split.2x1" : "rectangle.stack")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Show the columns side by side, or as pages to swipe")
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
        }
        .padding(14)
        .frame(width: innerWidth + 28, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .compositingGroup()
        .shadow(color: .black.opacity(selected ? 0.16 : 0.08), radius: selected ? 18 : 12, y: 6)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.used).offset(x: -5, y: portY - 5)
        }
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.series(1), wire: wire).offset(x: 5, y: portY - 5)
        }
        .wireTarget(wire)
        .contentShape(shape)
        .onTapGesture {
            columnMenu = nil
            selection = .menuItem(entry.id)
        }
    }

    // MARK: Menu bar strip

    private var menuBarStrip: some View {
        let target = SurfaceTarget.menuBar(itemID: entry.id)
        return HStack(spacing: 4) {
            ForEach(entry.menuBar) { block in
                chip(block, in: target)
            }
            if entry.menuBar.isEmpty {
                Text("Drag or click blocks to add to menu bar")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .frame(minWidth: 200, alignment: .leading)
        .background(
            highlightedTarget == target ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(highlightedTarget == target || activeTarget == target ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .reportTargetFrame(target, in: rootSpace)
        .onTapGesture {
            activeTarget = target
            selection = .menuItem(entry.id)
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
                        .font(.caption2.weight(index == current ? .semibold : .regular))
                        .foregroundStyle(index == current ? .primary : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(index == current ? Color.primary.opacity(0.12) : Color.clear))
                }
                .buttonStyle(.plain)
            }
            Button {
                edit.addColumn()
                activePage = entry.columns.count
            } label: {
                Label("Page", systemImage: "plus")
                    .font(.caption2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Add a page")
        }
    }

    // MARK: Columns

    private func columnView(_ index: Int, _ column: MenuColumn) -> some View {
        let target = SurfaceTarget.column(itemID: entry.id, columnID: column.id)
        let dropHover = highlightedTarget == target
        let active = activeTarget == target
        let rows = BlockStack.rows(column.blocks)
        let rowStarts = rows.indices.map { rows[..<$0].reduce(0) { $0 + $1.count } }

        return VStack(alignment: .leading, spacing: 6) {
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
                    Text(active ? "Add a block with the plus below, or drop one here" : "Drop blocks here, or click to add one")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 72)
                }
                if active {
                    plusLine(at: column.blocks.count, in: target)
                }
            }
            .padding(10)
            .frame(width: CGFloat(max(240, column.width)))
            .background(
                dropHover ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(dropHover || active ? Color.accentColor : Color.primary.opacity(0.07), lineWidth: dropHover || active ? 1.5 : 1)
            )
            .reportTargetFrame(target, in: rootSpace)
            .onTapGesture {
                columnMenu = nil
                activeTarget = target
                selection = .menuItem(entry.id)
            }
        }
    }

    private func columnHeader(_ index: Int, _ column: MenuColumn) -> some View {
        HStack(spacing: 6) {
            Text(column.shownTitle(at: index))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            if let topic = topicLabel(column.topic) {
                Text(topic)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                columnMenu = columnMenu == column.id ? nil : column.id
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 22, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Move or remove this column")
        }
        .overlay(alignment: .topTrailing) {
            if columnMenu == column.id {
                columnMenuView(index, column)
                    .offset(y: 22)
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
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .compositingGroup()
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
    }

    private func menuRow(_ title: String, _ symbol: String, enabled: Bool, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            columnMenu = nil
            action()
        } label: {
            Label(title, systemImage: symbol)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(destructive ? Palette.out : Color.primary)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    /// A thin line between blocks with a plus at its start: a click opens the block library to
    /// add a block at that spot.
    private func plusLine(at index: Int, in target: SurfaceTarget) -> some View {
        StudioPlusLine(rootSpace: rootSpace) { point in
            edit.openLibrary(StudioBlockDrag.DropTarget(target: target, index: index), point)
        }
    }

    private var ghostColumn: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(spacing: 4) {
            Label("Column", systemImage: "plus")
                .font(.callout.weight(.semibold))
            Text("or drop a block here")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(ghostHot ? Color.accentColor : Color.primary)
        .frame(width: Self.ghostWidth)
        .frame(minHeight: 120)
        .background(ghostHot ? Color.accentColor.opacity(0.08) : Color.clear, in: shape)
        .overlay(shape.strokeBorder(ghostHot ? Color.accentColor : Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .contentShape(shape)
        .onTapGesture {
            columnMenu = nil
            edit.addColumn()
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: StudioGhostFramesKey.self, value: [entry.id: geometry.frame(in: .named(rootSpace))])
            }
        }
        .help("Add a column")
        .findable("ghost-column")
    }

    private func chip(_ block: Block, in target: SurfaceTarget) -> some View {
        StudioBlockChip(
            block: block,
            target: target,
            content: content,
            selected: selection == .block(block.id),
            lifted: drag?.previewID == block.id,
            held: drag?.heldID == block.id,
            rootSpace: rootSpace,
            dragCallbacks: dragCallbacks
        ) {
            columnMenu = nil
            selection = .block(block.id)
            activeTarget = target
        }
        .findable("block:\(block.id)")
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
