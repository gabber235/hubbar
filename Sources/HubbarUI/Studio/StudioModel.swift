import HubbarCore
import SwiftUI

/// Whatever is currently selected on the unified infinite canvas studio.
public enum StudioSelection: Hashable, Sendable {
    case source(String)
    case pool(String)
    case menuItem(String)
    case hoverPanel(String)
    case block(String)
    /// A wire, by `StudioLink.id`.
    case link(String)
    /// A canvas area, by `CanvasArea.id`.
    case area(String)
    /// A sticky note, by `CanvasNote.id`. A selected note is being edited.
    case note(String)

    /// The node this selection is, if it is one.
    var node: StudioNode? {
        switch self {
        case let .source(id): .source(id)
        case let .pool(id): .pool(id)
        case let .menuItem(id): .item(id)
        case let .hoverPanel(id): .hover(id)
        case .block, .link, .area, .note: nil
        }
    }

    /// The wires to draw at full strength while `picked` are; the rest fade so their own wires stand
    /// out. Nil means every wire, as when nothing (or nothing with wires, such as an area) is.
    public static func emphasizedLinks(for picked: [StudioSelection], in links: [StudioLink]) -> Set<String>? {
        let own = Set(picked.compactMap { if case let .link(id) = $0 { id } else { nil } })
        let nodes = Set(picked.compactMap(\.node))
        guard !own.isEmpty || !nodes.isEmpty else { return nil }
        return own.union(links.filter { nodes.contains($0.from) || nodes.contains($0.to) }.map(\.id))
    }
}

/// Actions the unified infinite canvas studio delegates to the host app (`AppModel`).
/// Nil closures degrade gracefully in offscreen previews (`HubbarLook`).
public struct StudioActions: Sendable {
    public var upsertSource: (@MainActor @Sendable (SourceConfig, [String: String]) -> String?)?
    /// Replaces every source at once: removing one and undo use it. A source that comes back gets its
    /// secrets from those given. Returns the secrets of the sources that went, or why it could not.
    public var replaceSources: (@MainActor @Sendable ([SourceConfig], RemovedSecrets) -> Result<RemovedSecrets, StudioRefusal>)?
    /// Reads every source now.
    public var refresh: (@MainActor @Sendable () -> Void)?
    public var renamePool: (@MainActor @Sendable (Pool, String, String) -> Void)?
    /// Replaces every configured budget at once; wires, panels and undo use it. Returns why it
    /// could not, or nil.
    public var replaceBudgets: (@MainActor @Sendable ([Config.Budget]) -> String?)?
    public var reorderPools: (@MainActor @Sendable ([String]) -> Void)?
    public var reorderAccounts: (@MainActor @Sendable ([String]) -> Void)?
    public var addCreditTopUp: (@MainActor @Sendable (String, Double, String?) -> String?)?
    public var syncNow: (@MainActor @Sendable () -> Void)?
    /// Tries a source once as the editor holds it, with any secret typed there.
    public var testSource: (@MainActor @Sendable (SourceConfig, [String: String]) async -> SourceCheck)?

    public init(
        upsertSource: (@MainActor @Sendable (SourceConfig, [String: String]) -> String?)? = nil,
        replaceSources: (@MainActor @Sendable ([SourceConfig], RemovedSecrets) -> Result<RemovedSecrets, StudioRefusal>)? = nil,
        refresh: (@MainActor @Sendable () -> Void)? = nil,
        renamePool: (@MainActor @Sendable (Pool, String, String) -> Void)? = nil,
        replaceBudgets: (@MainActor @Sendable ([Config.Budget]) -> String?)? = nil,
        reorderPools: (@MainActor @Sendable ([String]) -> Void)? = nil,
        reorderAccounts: (@MainActor @Sendable ([String]) -> Void)? = nil,
        addCreditTopUp: (@MainActor @Sendable (String, Double, String?) -> String?)? = nil,
        syncNow: (@MainActor @Sendable () -> Void)? = nil,
        testSource: (@MainActor @Sendable (SourceConfig, [String: String]) async -> SourceCheck)? = nil
    ) {
        self.upsertSource = upsertSource
        self.replaceSources = replaceSources
        self.refresh = refresh
        self.renamePool = renamePool
        self.replaceBudgets = replaceBudgets
        self.reorderPools = reorderPools
        self.reorderAccounts = reorderAccounts
        self.addCreditTopUp = addCreditTopUp
        self.syncNow = syncNow
        self.testSource = testSource
    }

    public static let preview = StudioActions()
}

/// Canvas geometry: where nodes go and which node lies under a point.
public enum StudioGraph {
    /// The topmost node whose frame (in world coordinates) contains `point`; later frames in
    /// `frames` are drawn above earlier ones.
    public static func node(at point: CGPoint, frames: [(node: StudioNode, frame: CGRect)]) -> StudioNode? {
        frames.last { $0.frame.contains(point) }?.node
    }

    /// Computes a stable default canvas position for any node that has not been placed yet.
    public static func defaultPosition(
        for node: StudioNode,
        sources: [SourceConfig],
        pools: [Pool],
        budgets: [Config.Budget] = [],
        items: [MenuBarEntry],
        hoverPanels: [HoverPanelLayout]
    ) -> CanvasPoint {
        switch node {
        case let .source(id):
            let index = sources.firstIndex { $0.id == id } ?? 0
            return CanvasPoint(x: 40, y: 40 + Double(index) * 140)
        case let .pool(id):
            let index = pools.firstIndex { $0.id == id } ?? 0
            let above = pools.prefix(index).reduce(0) { $0 + cardHeight(of: $1, budgets: budgets) + 28 }
            return CanvasPoint(x: 344, y: 40 + above)
        case let .item(id):
            let index = items.firstIndex { $0.id == id } ?? 0
            return CanvasPoint(x: menuX, y: 40 + Double(index) * 520)
        case let .hover(id):
            let index = hoverPanels.firstIndex { $0.id == id } ?? 0
            let maxCols = items.map { $0.presentation == .columns ? $0.columns.count : 1 }.max() ?? 1
            let ghost = items.contains { $0.presentation == .columns } ? Double(MenuItemCanvasCard.ghostSpace) : 0
            return CanvasPoint(x: menuX + Double(maxCols) * 355 + ghost + editorGap - 20, y: 40 + Double(index) * 430)
        }
    }

    /// Room for the wires that end at a menu bar item, which come from every budget.
    private static let wireGap: Double = 150
    /// Room for an editor between a menu bar item and the panels it opens, so it covers neither.
    private static let editorGap: Double = 396
    private static let menuX = 344 + Double(BudgetCanvasCard.closedWidth) + wireGap

    /// About how tall a budget's card is before it is measured.
    static func cardHeight(of pool: Pool, budgets: [Config.Budget]) -> Double {
        let steps = budgets.budget(pool.id)?.steps.count ?? 1
        return steps > 1 ? 56 + Double(steps) * 44 : 100
    }

    /// Computes a balanced left-to-right layout across Sources, Pools, Menu Bar Items, and Hover
    /// Panels that aligns connected nodes near their neighbors' vertical centers and minimizes
    /// total wire travel distance instead of stacking every column against the top edge.
    public static func arrangedPositions(
        sources: [SourceConfig],
        pools: [Pool],
        budgets: [Config.Budget] = [],
        items: [MenuBarEntry],
        hoverPanels: [HoverPanelLayout],
        links: [StudioLink],
        nodeSizes: [StudioNode: CGSize] = [:]
    ) -> (positions: [StudioNode: CanvasPoint], bounds: CGRect) {
        let sourceIDs = sources.map { StudioNode.source($0.id) }
        let poolIDs = pools.map { StudioNode.pool($0.id) }
        let itemIDs = items.map { StudioNode.item($0.id) }
        let hoverIDs = hoverPanels.map { StudioNode.hover($0.id) }

        func size(for node: StudioNode) -> CGSize {
            if let measured = nodeSizes[node], measured.width > 10, measured.height > 10 {
                return measured
            }
            switch node {
            case .source: return CGSize(width: 244, height: 104)
            case let .pool(id):
                let height = pools.first { $0.id == id }.map { cardHeight(of: $0, budgets: budgets) } ?? 100
                return CGSize(width: Double(BudgetCanvasCard.closedWidth), height: height)
            case let .item(id):
                if let entry = items.first(where: { $0.id == id }) {
                    let visibleCols = entry.presentation == .columns ? entry.columns : Array(entry.columns.prefix(1))
                    let colWidth = visibleCols.reduce(0.0) { $0 + max(240, $1.width) } + Double(max(0, visibleCols.count - 1)) * 12
                    let maxBlocks = visibleCols.map(\.blocks.count).max() ?? 1
                    let ghost = entry.presentation == .columns ? Double(MenuItemCanvasCard.ghostSpace) : 0
                    return CGSize(width: colWidth + ghost + 28, height: max(220, Double(maxBlocks) * 76 + 110))
                }
                return CGSize(width: 348, height: 480)
            case let .hover(id):
                if let panel = hoverPanels.first(where: { $0.id == id }) {
                    return CGSize(width: max(240, panel.width) + 28, height: max(180, Double(panel.blocks.count) * 66 + 80))
                }
                return CGSize(width: 328, height: 380)
            }
        }

        // Build adjacency map (undirected across layers) for barycenter alignment.
        var neighbors: [StudioNode: [StudioNode]] = [:]
        for link in links {
            neighbors[link.from, default: []].append(link.to)
            neighbors[link.to, default: []].append(link.from)
        }

        let verticalGap: Double = 28

        let layers: [[StudioNode]] = [sourceIDs, poolIDs, itemIDs, hoverIDs].filter { !$0.isEmpty }
        guard !layers.isEmpty else { return ([:], .zero) }

        func layerHeight(_ ids: [StudioNode]) -> Double {
            guard !ids.isEmpty else { return 0 }
            let totalH = ids.reduce(0.0) { $0 + Double(size(for: $1).height) }
            return totalH + Double(max(0, ids.count - 1)) * verticalGap
        }

        // First lay out every layer centered around a shared horizontal axis `midY`.
        let tallest = layers.map(layerHeight).max() ?? 400
        let midY = tallest / 2.0 + 60.0

        var yTop: [StudioNode: Double] = [:]
        func stackCentered(_ ids: [StudioNode], around center: Double) {
            let total = layerHeight(ids)
            var cursor = center - total / 2.0
            for id in ids {
                yTop[id] = cursor
                cursor += Double(size(for: id).height) + verticalGap
            }
        }

        for layer in layers {
            stackCentered(layer, around: midY)
        }

        // Iteratively align each layer toward the vertical center of its connected neighbors in
        // adjacent layers, resolving overlaps while keeping clusters centered on their ideals.
        func centerY(of id: StudioNode) -> Double {
            (yTop[id] ?? midY) + Double(size(for: id).height) / 2.0
        }

        func placeLayer(_ ids: [StudioNode], against referenceSet: Set<StudioNode>) {
            guard !ids.isEmpty else { return }
            let ranked: [(id: StudioNode, original: Int, idealCenter: Double, hasLink: Bool)] = ids.enumerated().map { idx, id in
                let linked = (neighbors[id] ?? []).filter { referenceSet.contains($0) }
                if linked.isEmpty {
                    return (id, idx, midY, false)
                }
                let avg = linked.map(centerY(of:)).reduce(0, +) / Double(linked.count)
                return (id, idx, avg, true)
            }
            let ordered = ranked.sorted { lhs, rhs in
                if lhs.hasLink != rhs.hasLink { return lhs.hasLink }
                if abs(lhs.idealCenter - rhs.idealCenter) > 1 { return lhs.idealCenter < rhs.idealCenter }
                return lhs.original < rhs.original
            }

            // Place nodes near their ideal top while enforcing minimum vertical spacing, then shift
            // connected clusters back toward their average ideal center so wire travel is minimized.
            struct PlacedBlock {
                var indices: [Int]
                var idealCenterSum: Double
                var top: Double
                var height: Double
            }
            var blocks: [PlacedBlock] = []
            for (idx, item) in ordered.enumerated() {
                let h = Double(size(for: item.id).height)
                var current = PlacedBlock(
                    indices: [idx],
                    idealCenterSum: item.idealCenter,
                    top: item.idealCenter - h / 2.0,
                    height: h
                )
                while let prev = blocks.last, prev.top + prev.height + verticalGap > current.top {
                    blocks.removeLast()
                    let mergedIndices = prev.indices + current.indices
                    let mergedHeight = prev.height + verticalGap + current.height
                    let mergedIdealSum = prev.idealCenterSum + current.idealCenterSum
                    let avgIdealCenter = mergedIdealSum / Double(mergedIndices.count)
                    current = PlacedBlock(
                        indices: mergedIndices,
                        idealCenterSum: mergedIdealSum,
                        top: avgIdealCenter - mergedHeight / 2.0,
                        height: mergedHeight
                    )
                }
                blocks.append(current)
            }

            for block in blocks {
                var cursor = block.top
                for idx in block.indices {
                    let id = ordered[idx].id
                    yTop[id] = cursor
                    cursor += Double(size(for: id).height) + verticalGap
                }
            }
        }

        // Sweep forward then backward so shorter columns (Sources, Hover Panels) center cleanly on
        // the taller columns (Pools, Menu Bar Items) they connect to.
        let orderedLayers = [sourceIDs, poolIDs, itemIDs, hoverIDs]
        for _ in 0 ..< 2 {
            // Forward pass: Pools follow Items/Sources, Hover follows Items
            if !poolIDs.isEmpty {
                placeLayer(poolIDs, against: Set(itemIDs))
            }
            if !sourceIDs.isEmpty {
                placeLayer(sourceIDs, against: Set(poolIDs + itemIDs))
            }
            if !hoverIDs.isEmpty {
                placeLayer(hoverIDs, against: Set(itemIDs))
            }
            if !itemIDs.isEmpty {
                placeLayer(itemIDs, against: Set(poolIDs + sourceIDs + hoverIDs))
            }
        }

        // Assign X coordinates left-to-right using actual column widths.
        var xPos: [StudioNode: Double] = [:]
        var cursorX: Double = 60
        for layer in orderedLayers where !layer.isEmpty {
            let maxW = layer.map { Double(size(for: $0).width) }.max() ?? 244
            for id in layer {
                xPos[id] = cursorX
            }
            cursorX += maxW + (layer == poolIDs ? wireGap : layer == itemIDs ? editorGap : 100)
        }

        // Normalize Y so the topmost node starts cleanly at y = 60.
        let minY = yTop.values.min() ?? 60
        let shiftY = 60 - minY

        var positions: [StudioNode: CanvasPoint] = [:]
        var minBoundsX = Double.infinity
        var minBoundsY = Double.infinity
        var maxBoundsX = -Double.infinity
        var maxBoundsY = -Double.infinity

        for layer in orderedLayers {
            for id in layer {
                let x = xPos[id] ?? 60
                let y = (yTop[id] ?? 60) + shiftY
                let s = size(for: id)
                positions[id] = CanvasPoint(x: x.rounded(), y: y.rounded())
                minBoundsX = min(minBoundsX, x)
                minBoundsY = min(minBoundsY, y)
                maxBoundsX = max(maxBoundsX, x + Double(s.width))
                maxBoundsY = max(maxBoundsY, y + Double(s.height))
            }
        }

        let bounds = minBoundsX.isFinite
            ? CGRect(x: minBoundsX, y: minBoundsY, width: max(1, maxBoundsX - minBoundsX), height: max(1, maxBoundsY - minBoundsY))
            : .zero
        return (positions, bounds)
    }
}
