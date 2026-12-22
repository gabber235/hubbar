import HubbarCore
import SwiftUI

/// The selection's editor, opened in place on the canvas: beside the box it edits, beside the box
/// that holds a selected block, or at the middle of a selected wire. It moves and zooms with the
/// canvas, so what it edits stays in view next to it.
extension InfiniteCanvasStudio {
    static let openEditorWidth: CGFloat = 340

    @ViewBuilder
    func openEditor(shownLayout: HubbarCore.Layout, preview: MenuContent, wires: [StudioLink]) -> some View {
        if let anchor = openEditorAnchor(shownLayout: shownLayout, preview: preview, wires: wires) {
            StudioInspector(
                layout: $layout,
                selection: $selection,
                activeTarget: $activeTarget,
                content: content.with(layout),
                budgets: document.budgets,
                editBudgets: editBudgets,
                actions: actions,
                links: wires,
                unlink: unlink,
                removeSource: removeSource
            )
            .frame(width: Self.openEditorWidth)
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1.5))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .findable("editor")
            .compositingGroup()
            .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                openEditorSize = size
                revealOpenEditor(preview: preview, wires: wires)
            }
            .offset(x: anchor.x, y: anchor.y)
            // Above every box and wire, so nothing covers the editor.
            .zIndex(20)
        }
    }

    /// The editor's top left in world units, or nil when the selection opens nothing here.
    func openEditorAnchor(shownLayout: HubbarCore.Layout, preview: MenuContent, wires: [StudioLink]) -> CGPoint? {
        switch selection {
        case let .source(id): beside(.source(id), shownLayout, preview)
        case let .pool(id): document.budgets.budget(id) == nil ? beside(.pool(id), shownLayout, preview) : nil
        case let .menuItem(id): beside(.item(id), shownLayout, preview)
        case let .hoverPanel(id): beside(.hover(id), shownLayout, preview)
        case let .block(id):
            switch shownLayout.locateAnywhere(id)?.target {
            case let .menuBar(itemID)?, let .column(itemID, _)?: beside(.item(itemID), shownLayout, preview)
            case let .hover(panelID)?: beside(.hover(panelID), shownLayout, preview)
            case nil: nil
            }
        case let .link(id):
            wires.first { $0.id == id }.map { link in
                let start = outputPort(for: link.from, in: shownLayout, preview: preview)
                let end = inputPort(for: link.to, in: shownLayout, preview: preview)
                return CGPoint(x: (start.x + end.x) / 2 - Self.openEditorWidth / 2, y: (start.y + end.y) / 2 + 18)
            }
        case .area, .note, nil: nil
        }
    }

    /// Slides the camera so the open editor is in view, when part of it would sit outside.
    func revealOpenEditor(preview: MenuContent, wires: [StudioLink]) {
        guard let anchor = openEditorAnchor(shownLayout: layout, preview: preview, wires: wires) else { return }
        let topLeft = viewport.screenPoint(for: CanvasPoint(x: anchor.x, y: anchor.y))
        let size = CGSize(width: openEditorSize.width * viewport.zoom, height: openEditorSize.height * viewport.zoom)
        let margin: CGFloat = 24
        var shift = CGSize.zero
        if topLeft.x + size.width > viewportSize.width - margin { shift.width = viewportSize.width - margin - (topLeft.x + size.width) }
        if topLeft.x + shift.width < margin { shift.width = margin - topLeft.x }
        if topLeft.y + size.height > viewportSize.height - 90 { shift.height = viewportSize.height - 90 - (topLeft.y + size.height) }
        if topLeft.y + shift.height < margin { shift.height = margin - topLeft.y }
        guard shift != .zero else { return }
        withAnimation(.snappy(duration: 0.3)) { viewport = viewport.translated(by: shift) }
    }

    /// Just right of a box, level with its top.
    private func beside(_ node: StudioNode, _ shownLayout: HubbarCore.Layout, _ preview: MenuContent) -> CGPoint {
        let pos = position(for: node, in: shownLayout, preview: preview)
        let width = nodeSizes[node]?.width ?? estimatedWidth(for: node, in: shownLayout)
        return CGPoint(x: pos.x + width + 18, y: pos.y)
    }
}
