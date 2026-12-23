import CoreGraphics
import HubbarCore
import SwiftUI

/// Live block drag-and-drop state for `InfiniteCanvasStudio`.
///
/// Supports dragging existing blocks within a column, across columns or menu bar items, into empty
/// columns, to or from menu bar strips and hover panels, as well as dragging new blocks straight
/// out of the right-hand palette onto any compatible surface target.
public struct StudioBlockDrag: Equatable, Sendable {
    public struct DropTarget: Equatable, Sendable {
        public let target: SurfaceTarget
        public let index: Int

        public init(target: SurfaceTarget, index: Int) {
            self.target = target
            self.index = index
        }
    }

    public enum Source: Equatable, Sendable {
        case existing(id: String, origin: SurfaceTarget)
        case palette(Block)

        /// Where a drag of it is measured: the panel lies over the canvas, not on it.
        var dragSpace: String {
            switch self {
            case .existing: StudioSpace.canvas
            case .palette: StudioSpace.root
            }
        }
    }

    public let block: Block
    public let source: Source
    /// Pointer offset from the lifted chip's top-left corner so it stays anchored under the cursor.
    public let grabOffset: CGPoint
    public let size: CGSize
    public var dropTarget: DropTarget?

    public var isNew: Bool {
        if case .palette = source { return true }
        return false
    }

    public var paletteBlock: Block? {
        if case let .palette(template) = source { return template }
        return nil
    }

    public init?(existingBlockID id: String, in layout: HubbarCore.Layout, start: CGPoint, frame: CGRect) {
        guard let located = layout.locateAnywhere(id), let block = layout.block(id) else { return nil }
        self.block = block
        self.source = .existing(id: id, origin: located.target)
        self.grabOffset = CGPoint(x: start.x - frame.minX, y: start.y - frame.minY)
        self.size = frame.size
        self.dropTarget = DropTarget(target: located.target, index: located.index)
    }

    public init(palette template: Block, start: CGPoint, frame: CGRect) {
        self.block = template.placed(on: .menu, id: UUID().uuidString)
        self.source = .palette(template)
        let previewSize = CGSize(width: min(max(frame.width, 140), 220), height: min(max(frame.height, 44), 96))
        self.size = previewSize
        self.grabOffset = CGPoint(x: previewSize.width / 2, y: 20)
        self.dropTarget = nil
    }

    /// Returns `layout` with the dragged block lifted from its old container and previewed in
    /// `dropTarget` (when over a valid target).
    public func apply(to layout: HubbarCore.Layout) -> HubbarCore.Layout {
        var result = layout
        if !isNew {
            result.remove(block.id)
        }
        if let dropTarget,
           layout.takes(block, at: dropTarget.target) {
            let placed = shown(on: dropTarget.target.surface, in: layout)
            var list = result[dropTarget.target]
            list.insert(placed, at: min(max(dropTarget.index, 0), list.count))
            result[dropTarget.target] = list
        }
        return result
    }

    /// The dragged block as `surface` gets it.
    func shown(on surface: Surface, in layout: HubbarCore.Layout? = nil) -> Block {
        if case let .palette(template) = source { return template.placed(on: surface, id: block.id) }
        return layout?.block(block.id) ?? block
    }

    /// The id the drop spot's copy of the block is drawn under.
    public var previewID: String { isNew ? block.id : block.id + "#drop" }

    /// The dragged block's own id: its view stays where it was, hidden and folded, until the drop.
    public var heldID: String? { isNew ? nil : block.id }

    /// Returns `layout` as drawn during the drag: a copy of the block at the drop spot, while the
    /// block itself stays where it was. SwiftUI ends a gesture whose view goes away without telling
    /// it the pointer was released, so the view that started the drag must stay until the drop.
    public func preview(of layout: HubbarCore.Layout) -> HubbarCore.Layout {
        guard !isNew else { return apply(to: layout) }
        guard let dropTarget,
              layout.takes(block, at: dropTarget.target) else { return layout }
        var result = layout
        var copy = layout.block(block.id) ?? block
        copy.id = previewID
        var list = result[dropTarget.target]
        // The drop index counts the other blocks; place the copy before the one it lands before.
        let others = list.filter { $0.id != block.id }
        let at = dropTarget.index < others.count
            ? list.firstIndex { $0.id == others[dropTarget.index].id } ?? list.count
            : list.count
        list.insert(copy, at: at)
        result[dropTarget.target] = list
        return result
    }

    /// Returns `layout` with the dragged block in a new last column of `itemID`: what dropping it on
    /// that menu's ghost column does. Nil when the item is gone.
    public func applyAsNewColumn(in itemID: String, to layout: HubbarCore.Layout) -> (layout: HubbarCore.Layout, columnID: String)? {
        var result = layout
        let placed = shown(on: .menu, in: layout)
        if !isNew { result.remove(block.id) }
        guard let columnID = result.addColumn(to: itemID, blocks: [placed]) else { return nil }
        return (result, columnID)
    }

    /// Resolves which `SurfaceTarget` and insertion index lie under `point`, in the same coordinates
    /// as the frames. A target also takes a point just beside it; `reach` scales how far, so it can
    /// stay the same distance on screen at every zoom.
    public static func resolveDropTarget(
        for drag: StudioBlockDrag,
        at point: CGPoint,
        in layout: HubbarCore.Layout,
        targetFrames: [SurfaceTarget: CGRect],
        blockFrames: [String: CGRect],
        reach: CGFloat = 1
    ) -> DropTarget? {
        let candidates = targetFrames.filter { target, frame in
            guard layout.takes(drag.block, at: target) else { return false }
            let beside = CGSize(width: 14 * reach, height: (target.surface == .menuBar ? 14 : 10) * reach)
            return frame.insetBy(dx: -beside.width, dy: -beside.height).contains(point)
        }
        // Prefer the smallest containing target frame when targets sit close together.
        guard let (target, _) = candidates.min(by: { lhs, rhs in
            lhs.value.width * lhs.value.height < rhs.value.width * rhs.value.height
        }) else {
            return nil
        }

        let others = drag.apply(to: layout)[target].filter { $0.id != drag.block.id }
        let placed = others.compactMap { block in blockFrames[block.id].map { (id: block.id, frame: $0) } }
        let index = insertionIndex(at: point, among: placed, horizontal: target.surface == .menuBar)
        return DropTarget(target: target, index: index)
    }

    /// Computes where a dropped block inserts among existing laid-out blocks: horizontal splits by
    /// `midX`; vertical rows split full-row blocks by `midY` and side-by-side tiles by `midX`.
    public static func insertionIndex(at point: CGPoint, among blocks: [(id: String, frame: CGRect)], horizontal: Bool) -> Int {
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

/// Preference keys reporting screen/root frames of Studio blocks, drop containers, and page tabs.
struct StudioBlockFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct StudioTargetFramesKey: PreferenceKey {
    static let defaultValue: [SurfaceTarget: CGRect] = [:]
    static func reduce(value: inout [SurfaceTarget: CGRect], nextValue: () -> [SurfaceTarget: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// `changed` and `ended` get the drag in the studio for a block from the panel, on the canvas view
/// for one on the canvas, and the block's frame in the space it reports it in.
struct StudioDragCallbacks {
    let changed: (StudioBlockDrag.Source, DragGesture.Value, CGRect) -> Void
    let ended: (StudioBlockDrag.Source, DragGesture.Value, CGRect) -> Void
}

extension View {
    func studioBlockDrag(_ source: StudioBlockDrag.Source, space: String, callbacks: StudioDragCallbacks) -> some View {
        modifier(StudioBlockDragModifier(source: source, space: space, callbacks: callbacks))
    }
}

private struct StudioBlockDragModifier: ViewModifier {
    let source: StudioBlockDrag.Source
    let space: String
    let callbacks: StudioDragCallbacks
    @State private var frame: CGRect = .zero
    @GestureState private var held = false
    @Environment(StudioDrags.self) private var drags: StudioDrags?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frame = $0 }
            .highPriorityGesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named(source.dragSpace))
                    .updating($held) { _, held, _ in held = true }
                    .onChanged { callbacks.changed(source, $0, frame) }
                    .onEnded { callbacks.ended(source, $0, frame) }
            )
            .onChange(of: held) { if !held { drags?.released() } }
    }
}
