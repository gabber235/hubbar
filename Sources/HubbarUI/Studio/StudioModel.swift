import HubbarCore
import SwiftUI

/// Whatever is currently selected on the unified infinite canvas studio.
public enum StudioSelection: Hashable, Sendable {
    case source(String)
    case pool(String)
    case menuItem(String)
    case hoverPanel(String)
    case block(String)
}

/// Actions the unified infinite canvas studio delegates to the host app (`AppModel`).
/// Nil closures degrade gracefully in offscreen previews (`HubbarLook`).
public struct StudioActions: Sendable {
    public var upsertSource: (@MainActor @Sendable (SourceConfig, [String: String]) -> String?)?
    public var deleteSource: (@MainActor @Sendable (String) -> Void)?
    public var upsertPool: (@MainActor @Sendable (Config.Pool) -> String?)?
    public var deletePool: (@MainActor @Sendable (String) -> Void)?
    public var renamePool: (@MainActor @Sendable (Pool, String, String) -> Void)?
    public var setPoolOverflow: (@MainActor @Sendable (String, String?) -> Void)?
    public var reorderPools: (@MainActor @Sendable ([String]) -> Void)?
    public var reorderAccounts: (@MainActor @Sendable ([String]) -> Void)?
    public var addCreditTopUp: (@MainActor @Sendable (String, Double, String?) -> String?)?
    public var syncNow: (@MainActor @Sendable () -> Void)?

    public init(
        upsertSource: (@MainActor @Sendable (SourceConfig, [String: String]) -> String?)? = nil,
        deleteSource: (@MainActor @Sendable (String) -> Void)? = nil,
        upsertPool: (@MainActor @Sendable (Config.Pool) -> String?)? = nil,
        deletePool: (@MainActor @Sendable (String) -> Void)? = nil,
        renamePool: (@MainActor @Sendable (Pool, String, String) -> Void)? = nil,
        setPoolOverflow: (@MainActor @Sendable (String, String?) -> Void)? = nil,
        reorderPools: (@MainActor @Sendable ([String]) -> Void)? = nil,
        reorderAccounts: (@MainActor @Sendable ([String]) -> Void)? = nil,
        addCreditTopUp: (@MainActor @Sendable (String, Double, String?) -> String?)? = nil,
        syncNow: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.upsertSource = upsertSource
        self.deleteSource = deleteSource
        self.upsertPool = upsertPool
        self.deletePool = deletePool
        self.renamePool = renamePool
        self.setPoolOverflow = setPoolOverflow
        self.reorderPools = reorderPools
        self.reorderAccounts = reorderAccounts
        self.addCreditTopUp = addCreditTopUp
        self.syncNow = syncNow
    }

    public static let preview = StudioActions()
}

/// A rendered wire on the infinite canvas, either derived automatically from live configuration
/// (source → pool, pool → overflow, pool → menu item, menu item → hover panel) or drawn explicitly.
public struct VisualWire: Identifiable, Hashable, Sendable {
    public enum Style: Hashable, Sendable {
        case data
        case overflow
        case hover
        case custom
    }

    public let id: String
    public let fromNode: String
    public let toNode: String
    public let style: Style
    public let explicitWireID: String?

    public init(id: String, fromNode: String, toNode: String, style: Style, explicitWireID: String? = nil) {
        self.id = id
        self.fromNode = fromNode
        self.toNode = toNode
        self.style = style
        self.explicitWireID = explicitWireID
    }
}

/// Derives every semantic and explicit wire connecting nodes on the unified infinite canvas.
public enum StudioGraph {
    public static func wires(layout: HubbarCore.Layout, content: MenuContent) -> [VisualWire] {
        var result: [VisualWire] = []
        var seen: Set<String> = []

        func add(_ wire: VisualWire) {
            let key = "\(wire.fromNode)->\(wire.toNode):\(wire.style)"
            if seen.insert(key).inserted {
                result.append(wire)
            }
        }

        // 1. Sources → Pools (via accounts owned by each source)
        let sourceIDs = Set(content.sources.map(\.id))
        for pool in content.pools {
            let poolAccounts = content.accounts.filter { pool.accounts.contains($0.id) }
            let owners = Set(poolAccounts.compactMap(\.sourceID))
            for owner in owners.sorted() where sourceIDs.contains(owner) {
                add(VisualWire(id: "src:\(owner)->pool:\(pool.id)", fromNode: "source:\(owner)", toNode: "pool:\(pool.id)", style: .data))
            }
            if owners.isEmpty, let firstCLI = content.sources.first(where: { $0.kind == .cliProxy }) {
                add(VisualWire(id: "src:\(firstCLI.id)->pool:\(pool.id)", fromNode: "source:\(firstCLI.id)", toNode: "pool:\(pool.id)", style: .data))
            }
        }

        // 2. Pool → Overflow Pool
        for pool in content.pools {
            if let overflow = pool.overflow, content.pools.contains(where: { $0.id == overflow }) {
                add(VisualWire(id: "ovf:\(pool.id)->\(overflow)", fromNode: "pool:\(pool.id)", toNode: "pool:\(overflow)", style: .overflow))
            }
        }

        // 3. Pools, Machine Sources, and Credit Sources → Menu Bar Items
        for item in layout.items {
            let blocks = item.menuBar + item.columns.flatMap(\.blocks)
            var referencedPools: Set<String> = []
            var referencedSources: Set<String> = []
            for block in blocks {
                switch block.subject {
                case .inUse:
                    if let active = content.pool(.inUse) { referencedPools.insert(active.id) }
                case let .pool(id):
                    referencedPools.insert(id)
                case let .machine(id):
                    referencedSources.insert(id)
                case let .creditAccount(id):
                    referencedSources.insert(id)
                }
                switch block.kind {
                case .pools, .accounts:
                    for pool in content.pools { referencedPools.insert(pool.id) }
                case .machines, .machineCPU, .machineMemory, .machineProcesses:
                    if case .inUse = block.subject {
                        for src in content.sources where src.kind == .machine { referencedSources.insert(src.id) }
                    }
                case .credits, .creditBalance, .creditBurn, .creditBreakdown:
                    if case .inUse = block.subject {
                        for src in content.sources where src.kind == .cloudCredits { referencedSources.insert(src.id) }
                    }
                default:
                    break
                }
            }
            for poolID in referencedPools.sorted() where content.pools.contains(where: { $0.id == poolID }) {
                add(VisualWire(id: "pool:\(poolID)->item:\(item.id)", fromNode: "pool:\(poolID)", toNode: "item:\(item.id)", style: .data))
            }
            for srcID in referencedSources.sorted() where sourceIDs.contains(srcID) {
                add(VisualWire(id: "src:\(srcID)->item:\(item.id)", fromNode: "source:\(srcID)", toNode: "item:\(item.id)", style: .data))
            }

            // 4. Menu Bar Item → Hover Panels
            var hoverIDs: Set<String> = []
            if let defaultHover = item.defaultHoverID { hoverIDs.insert(defaultHover) }
            for block in blocks {
                if let customHover = block.options["hoverPanel"], !customHover.isEmpty {
                    hoverIDs.insert(customHover)
                }
            }
            for hoverID in hoverIDs.sorted() where layout.hoverPanels.contains(where: { $0.id == hoverID }) {
                add(VisualWire(id: "item:\(item.id)->hover:\(hoverID)", fromNode: "item:\(item.id)", toNode: "hover:\(hoverID)", style: .hover))
            }
        }

        // 5. Explicit user-drawn wires
        for wire in layout.canvas.wires {
            add(VisualWire(id: "wire:\(wire.id)", fromNode: wire.fromNode, toNode: wire.toNode, style: .custom, explicitWireID: wire.id))
        }

        return result
    }

    /// Computes a stable default canvas position for any node that has not been placed yet.
    public static func defaultPosition(
        for nodeID: String,
        sources: [SourceConfig],
        pools: [Pool],
        items: [MenuBarEntry],
        hoverPanels: [HoverPanelLayout]
    ) -> CanvasPoint {
        if nodeID.hasPrefix("source:") {
            let id = String(nodeID.dropFirst(7))
            let index = sources.firstIndex { $0.id == id } ?? 0
            return CanvasPoint(x: 40, y: 40 + Double(index) * 140)
        }
        if nodeID.hasPrefix("pool:") {
            let id = String(nodeID.dropFirst(5))
            let index = pools.firstIndex { $0.id == id } ?? 0
            return CanvasPoint(x: 344, y: 40 + Double(index) * 130)
        }
        if nodeID.hasPrefix("item:") {
            let id = String(nodeID.dropFirst(5))
            let index = items.firstIndex { $0.id == id } ?? 0
            return CanvasPoint(x: 650, y: 40 + Double(index) * 520)
        }
        if nodeID.hasPrefix("hover:") {
            let id = String(nodeID.dropFirst(6))
            let index = hoverPanels.firstIndex { $0.id == id } ?? 0
            let maxCols = items.map { $0.presentation == .columns ? $0.columns.count : 1 }.max() ?? 1
            return CanvasPoint(x: 650 + Double(maxCols) * 355 + 75, y: 40 + Double(index) * 430)
        }
        return CanvasPoint(x: 100, y: 100)
    }

    /// Computes a balanced left-to-right layout across Sources, Pools, Menu Bar Items, and Hover
    /// Panels that aligns connected nodes near their neighbors' vertical centers and minimizes
    /// total wire travel distance instead of stacking every column against the top edge.
    public static func arrangedPositions(
        sources: [SourceConfig],
        pools: [Pool],
        items: [MenuBarEntry],
        hoverPanels: [HoverPanelLayout],
        wires: [VisualWire],
        nodeSizes: [String: CGSize] = [:]
    ) -> (positions: [String: CanvasPoint], bounds: CGRect) {
        let sourceIDs = sources.map { "source:\($0.id)" }
        let poolIDs = pools.map { "pool:\($0.id)" }
        let itemIDs = items.map { "item:\($0.id)" }
        let hoverIDs = hoverPanels.map { "hover:\($0.id)" }

        func size(for nodeID: String) -> CGSize {
            if let measured = nodeSizes[nodeID], measured.width > 10, measured.height > 10 {
                return measured
            }
            if nodeID.hasPrefix("source:") { return CGSize(width: 244, height: 104) }
            if nodeID.hasPrefix("pool:") { return CGSize(width: 244, height: 96) }
            if nodeID.hasPrefix("item:") {
                let id = String(nodeID.dropFirst(5))
                if let entry = items.first(where: { $0.id == id }) {
                    let visibleCols = entry.presentation == .columns ? entry.columns : Array(entry.columns.prefix(1))
                    let colWidth = visibleCols.reduce(0.0) { $0 + max(240, $1.width) } + Double(max(0, visibleCols.count - 1)) * 12
                    let maxBlocks = visibleCols.map(\.blocks.count).max() ?? 1
                    return CGSize(width: colWidth + 28, height: max(220, Double(maxBlocks) * 76 + 110))
                }
                return CGSize(width: 348, height: 480)
            }
            if nodeID.hasPrefix("hover:") {
                let id = String(nodeID.dropFirst(6))
                if let panel = hoverPanels.first(where: { $0.id == id }) {
                    return CGSize(width: max(240, panel.width) + 28, height: max(180, Double(panel.blocks.count) * 66 + 80))
                }
                return CGSize(width: 328, height: 380)
            }
            return CGSize(width: 244, height: 100)
        }

        // Build adjacency map (undirected across layers) for barycenter alignment.
        var neighbors: [String: [String]] = [:]
        for wire in wires {
            neighbors[wire.fromNode, default: []].append(wire.toNode)
            neighbors[wire.toNode, default: []].append(wire.fromNode)
        }

        let verticalGap: Double = 28
        let horizontalGap: Double = 96

        let layers: [[String]] = [sourceIDs, poolIDs, itemIDs, hoverIDs].filter { !$0.isEmpty }
        guard !layers.isEmpty else { return ([:], .zero) }

        func layerHeight(_ ids: [String]) -> Double {
            guard !ids.isEmpty else { return 0 }
            let totalH = ids.reduce(0.0) { $0 + Double(size(for: $1).height) }
            return totalH + Double(max(0, ids.count - 1)) * verticalGap
        }

        // First lay out every layer centered around a shared horizontal axis `midY`.
        let tallest = layers.map(layerHeight).max() ?? 400
        let midY = tallest / 2.0 + 60.0

        var yTop: [String: Double] = [:]
        func stackCentered(_ ids: [String], around center: Double) {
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
        func centerY(of id: String) -> Double {
            (yTop[id] ?? midY) + Double(size(for: id).height) / 2.0
        }

        func placeLayer(_ ids: [String], against referenceSet: Set<String>) {
            guard !ids.isEmpty else { return }
            let ranked: [(id: String, original: Int, idealCenter: Double, hasLink: Bool)] = ids.enumerated().map { idx, id in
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
        var xPos: [String: Double] = [:]
        var cursorX: Double = 60
        for layer in orderedLayers where !layer.isEmpty {
            let maxW = layer.map { Double(size(for: $0).width) }.max() ?? 244
            for id in layer {
                xPos[id] = cursorX
            }
            cursorX += maxW + horizontalGap
        }

        // Normalize Y so the topmost node starts cleanly at y = 60.
        let minY = yTop.values.min() ?? 60
        let shiftY = 60 - minY

        var positions: [String: CanvasPoint] = [:]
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
