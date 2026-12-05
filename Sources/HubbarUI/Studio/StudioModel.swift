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
    public var addCreditTopUp: (@MainActor @Sendable (String, Double, String?) -> String?)?
    public var syncNow: (@MainActor @Sendable () -> Void)?

    public init(
        upsertSource: (@MainActor @Sendable (SourceConfig, [String: String]) -> String?)? = nil,
        deleteSource: (@MainActor @Sendable (String) -> Void)? = nil,
        upsertPool: (@MainActor @Sendable (Config.Pool) -> String?)? = nil,
        deletePool: (@MainActor @Sendable (String) -> Void)? = nil,
        renamePool: (@MainActor @Sendable (Pool, String, String) -> Void)? = nil,
        setPoolOverflow: (@MainActor @Sendable (String, String?) -> Void)? = nil,
        addCreditTopUp: (@MainActor @Sendable (String, Double, String?) -> String?)? = nil,
        syncNow: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.upsertSource = upsertSource
        self.deleteSource = deleteSource
        self.upsertPool = upsertPool
        self.deletePool = deletePool
        self.renamePool = renamePool
        self.setPoolOverflow = setPoolOverflow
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
}
