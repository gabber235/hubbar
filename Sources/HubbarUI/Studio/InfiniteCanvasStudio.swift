import HubbarCore
import SwiftUI

/// The unified infinite canvas studio: Sources, Pools (with overflow chains), Menu Bar Items
/// (with multi-column or swipeable menus), and Named Hover Panels all sit together on one pan/zoom
/// canvas connected by live Bezier wires. Clicking any node opens its inline configuration in the
/// right inspector, so everything lives and connects in one place.
public struct InfiniteCanvasStudio: View {
    @Binding var layout: HubbarCore.Layout
    let content: MenuContent
    let actions: StudioActions
    @State private var selection: StudioSelection?
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize?
    @State private var zoom: CGFloat = 0.68
    @State private var zoomStart: CGFloat?
    @State private var draggingNode: (id: String, startPos: CanvasPoint, delta: CGSize)?
    @State private var wiringFrom: (nodeID: String, point: CGPoint)?
    @State private var wireCursor: CGPoint = .zero
    @State private var nodeSizes: [String: CGSize] = [:]
    @State private var activeTarget: SurfaceTarget?

    @Environment(\.colorScheme) private var colorScheme

    public init(
        layout: Binding<HubbarCore.Layout>,
        content: MenuContent,
        actions: StudioActions = .preview,
        selection: StudioSelection? = nil
    ) {
        _layout = layout
        self.content = content
        self.actions = actions
        _selection = State(initialValue: selection)
    }

    public var body: some View {
        let preview = content.with(layout)
        let wires = StudioGraph.wires(layout: layout, content: preview)
        HStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                canvasStage(preview: preview, wires: wires)
                floatingToolbar
                    .padding(.bottom, 18)
            }
            Divider()
            StudioInspector(
                layout: $layout,
                selection: $selection,
                activeTarget: $activeTarget,
                content: preview,
                actions: actions
            )
            .frame(width: 340)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, colorScheme)
        }
        .foregroundStyle(.primary)
        .onDeleteCommand { handleDelete() }
        .onExitCommand {
            wiringFrom = nil
            selection = nil
        }
    }

    // MARK: Infinite Canvas Stage

    private func canvasStage(preview: MenuContent, wires: [VisualWire]) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                DotGridBackground(offset: pan, scale: zoom)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selection = nil
                        wiringFrom = nil
                    }
                    .gesture(panGesture)

                // World-space canvas layer (wires underneath all live cards)
                ZStack(alignment: .topLeading) {
                    wiresLayer(wires: wires, preview: preview)

                    // 1. Source Nodes
                    ForEach(preview.sources) { source in
                        let nodeID = "source:\(source.id)"
                        let pos = position(for: nodeID, in: preview)
                        SourceCanvasCard(
                            source: source,
                            health: preview.sourceHealth[source.id] ?? .idle,
                            accountCount: preview.accounts.filter { $0.sourceID == source.id }.count,
                            selected: selection == .source(source.id),
                            portY: Self.portY(for: nodeID),
                            onSelect: { selection = .source(source.id) },
                            onStartWire: { startWire(from: nodeID, in: preview) },
                            onEndWire: { completeWire(to: nodeID) }
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[nodeID] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(nodeID: nodeID, startPos: pos))
                    }

                    // 2. Pool Nodes
                    ForEach(preview.pools) { pool in
                        let nodeID = "pool:\(pool.id)"
                        let pos = position(for: nodeID, in: preview)
                        PoolCanvasCard(
                            pool: pool,
                            content: preview,
                            selected: selection == .pool(pool.id),
                            portY: Self.portY(for: nodeID),
                            onSelect: { selection = .pool(pool.id) },
                            onStartWire: { startWire(from: nodeID, in: preview) },
                            onEndWire: { completeWire(to: nodeID) }
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[nodeID] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(nodeID: nodeID, startPos: pos))
                    }

                    // 3. Menu Bar Item + Multi-Column / Swipeable Menu Nodes
                    ForEach(layout.items) { entry in
                        let nodeID = "item:\(entry.id)"
                        let pos = position(for: nodeID, in: preview)
                        MenuItemCanvasCard(
                            entry: entry,
                            content: preview,
                            selection: $selection,
                            activeTarget: $activeTarget,
                            portY: Self.portY(for: nodeID),
                            onAddColumn: {
                                let num = entry.columns.count + 1
                                _ = layout.addColumn(to: entry.id, title: "Column \(num)")
                            },
                            onTogglePresentation: {
                                if let idx = layout.items.firstIndex(where: { $0.id == entry.id }) {
                                    layout.items[idx].presentation = layout.items[idx].presentation == .columns ? .pages : .columns
                                }
                            },
                            onStartWire: { startWire(from: nodeID, in: preview) },
                            onEndWire: { completeWire(to: nodeID) }
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[nodeID] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(nodeID: nodeID, startPos: pos))
                    }

                    // 4. Named Hover Submenu Panel Nodes
                    ForEach(layout.hoverPanels) { panel in
                        let nodeID = "hover:\(panel.id)"
                        let pos = position(for: nodeID, in: preview)
                        HoverPanelCanvasCard(
                            panel: panel,
                            content: preview,
                            selection: $selection,
                            activeTarget: $activeTarget,
                            portY: Self.portY(for: nodeID),
                            onEndWire: { completeWire(to: nodeID) }
                        )
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { nodeSizes[nodeID] = $0 }
                        .offset(x: pos.x, y: pos.y)
                        .gesture(nodeDragGesture(nodeID: nodeID, startPos: pos))
                    }
                }
                .scaleEffect(zoom, anchor: .topLeading)
                .offset(x: pan.width, y: pan.height)
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
            .gesture(magnifyGesture)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: Live Bezier Wires Layer

    private func wiresLayer(wires: [VisualWire], preview: MenuContent) -> some View {
        let bounds = wireBounds(wires: wires, preview: preview)
        return Canvas { context, _ in
            let ox = bounds.minX
            let oy = bounds.minY
            for wire in wires {
                let start = outputPort(for: wire.fromNode, in: preview)
                let end = inputPort(for: wire.toNode, in: preview)
                let shiftedStart = CGPoint(x: start.x - ox, y: start.y - oy)
                let shiftedEnd = CGPoint(x: end.x - ox, y: end.y - oy)
                let path = bezierPath(from: shiftedStart, to: shiftedEnd, isLoopback: wire.style == .overflow)
                let (color, dashed) = wireStyle(wire.style)
                let style = dashed
                    ? StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 5])
                    : StrokeStyle(lineWidth: 2, lineCap: .round)
                context.stroke(path, with: .color(color.opacity(0.68)), style: style)
            }

            if let active = wiringFrom {
                let shiftedStart = CGPoint(x: active.point.x - ox, y: active.point.y - oy)
                let shiftedEnd = CGPoint(x: wireCursor.x - ox, y: wireCursor.y - oy)
                let path = bezierPath(from: shiftedStart, to: shiftedEnd, isLoopback: false)
                context.stroke(path, with: .color(Color.accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 4]))
            }
        }
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
        .offset(x: bounds.minX, y: bounds.minY)
        .allowsHitTesting(false)
    }

    private func wireBounds(wires: [VisualWire], preview: MenuContent) -> CGRect {
        var minX: CGFloat = 0
        var minY: CGFloat = 0
        var maxX: CGFloat = 1600
        var maxY: CGFloat = 1000
        for wire in wires {
            for pt in [outputPort(for: wire.fromNode, in: preview), inputPort(for: wire.toNode, in: preview)] {
                minX = min(minX, pt.x - 120)
                minY = min(minY, pt.y - 120)
                maxX = max(maxX, pt.x + 120)
                maxY = max(maxY, pt.y + 120)
            }
        }
        if let active = wiringFrom {
            for pt in [active.point, wireCursor] {
                minX = min(minX, pt.x - 120)
                minY = min(minY, pt.y - 120)
                maxX = max(maxX, pt.x + 120)
                maxY = max(maxY, pt.y + 120)
            }
        }
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    /// Fixed Y distance from the top edge of each card to the center of its input/output ports,
    /// shared verbatim by the card's `CanvasPort` overlays and the wire endpoints.
    private static func portY(for nodeID: String) -> CGFloat {
        if nodeID.hasPrefix("item:") { return 58 }
        return 44
    }

    private func outputPort(for nodeID: String, in preview: MenuContent) -> CGPoint {
        let pos = position(for: nodeID, in: preview)
        let width = nodeSizes[nodeID]?.width ?? estimatedWidth(for: nodeID)
        return CGPoint(x: pos.x + width, y: pos.y + Self.portY(for: nodeID))
    }

    private func inputPort(for nodeID: String, in preview: MenuContent) -> CGPoint {
        let pos = position(for: nodeID, in: preview)
        return CGPoint(x: pos.x, y: pos.y + Self.portY(for: nodeID))
    }

    private func estimatedWidth(for nodeID: String) -> CGFloat {
        if nodeID.hasPrefix("source:") || nodeID.hasPrefix("pool:") { return 244 }
        if nodeID.hasPrefix("item:") {
            let id = String(nodeID.dropFirst(5))
            if let entry = layout.items.first(where: { $0.id == id }) {
                let cols = entry.presentation == .columns ? max(1, entry.columns.count) : 1
                let colWidths = entry.columns.prefix(cols).reduce(0.0) { $0 + max(240, $1.width) }
                return CGFloat(colWidths) + CGFloat(max(0, cols - 1)) * 12 + 28
            }
            return 348
        }
        if nodeID.hasPrefix("hover:") {
            let id = String(nodeID.dropFirst(6))
            return CGFloat(max(240, layout.hoverPanels.first(where: { $0.id == id })?.width ?? 300)) + 28
        }
        return 244
    }

    private func bezierPath(from start: CGPoint, to end: CGPoint, isLoopback: Bool) -> Path {
        var path = Path()
        path.move(to: start)
        if isLoopback, abs(end.x - start.x) < 120 {
            let bow = max(48, abs(end.y - start.y) * 0.35)
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + bow, y: start.y),
                control2: CGPoint(x: end.x - bow, y: end.y)
            )
        } else {
            let dx = max(55, abs(end.x - start.x) * 0.48)
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + dx, y: start.y),
                control2: CGPoint(x: end.x - dx, y: end.y)
            )
        }
        return path
    }

    private func wireStyle(_ style: VisualWire.Style) -> (Color, Bool) {
        switch style {
        case .data: (Palette.used, false)
        case .overflow: (Palette.tight, true)
        case .hover: (Palette.series(1), true)
        case .custom: (Color.accentColor, false)
        }
    }

    // MARK: Floating Creation & Zoom Dock

    private var floatingToolbar: some View {
        HStack(spacing: 8) {
            Menu {
                Button("CLIProxy Hub", systemImage: "server.rack") { addSource(.cliProxy) }
                Button("Antigravity CLI (agy)", systemImage: "terminal") { addSource(.antigravity) }
                Button("Machine Agent (hubbar-node)", systemImage: "desktopcomputer") { addSource(.machine) }
                Button("Cloud Credits Provider", systemImage: "creditcard") { addSource(.cloudCredits) }
            } label: {
                Label("Source", systemImage: "plus.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Divider().frame(height: 16)

            Button {
                let id = "pool-\(UUID().uuidString.prefix(6).lowercased())"
                let newPool = Config.Pool(id: id, name: "New Pool", accounts: [])
                _ = actions.upsertPool?(newPool)
                selection = .pool(id)
            } label: {
                Label("Pool", systemImage: "square.stack.3d.up")
            }
            .buttonStyle(.plain)

            Button {
                let count = layout.items.count + 1
                let id = layout.addMenuBarItem(
                    name: "Item \(count)",
                    menuBar: [Block(kind: .name, width: .compact), Block(kind: .outlook, width: .regular)],
                    blocks: [Block(kind: .outlook, width: .wide), Block(kind: .pools, width: .wide)]
                )
                selection = .menuItem(id)
            } label: {
                Label("Menu Bar Item", systemImage: "menubar.rectangle")
            }
            .buttonStyle(.plain)

            Button {
                let count = layout.hoverPanels.count + 1
                let id = layout.addHoverPanel(
                    name: "Hover \(count)",
                    trigger: .pool,
                    blocks: [Block(kind: .name, width: .wide), Block(kind: .today, width: .wide)]
                )
                selection = .hoverPanel(id)
            } label: {
                Label("Hover Panel", systemImage: "rectangle.on.rectangle")
            }
            .buttonStyle(.plain)

            Divider().frame(height: 16)

            Button {
                withAnimation(.snappy(duration: 0.3)) {
                    layout.autoArrange(sourceIDs: content.sources.map(\.id), poolIDs: content.pools.map(\.id))
                    pan = .zero
                    zoom = 0.68
                }
            } label: {
                Label("Arrange", systemImage: "sparkles.rectangle.stack")
            }
            .buttonStyle(.plain)
            .help("Auto-arrange all nodes on the canvas")

            Divider().frame(height: 16)

            HStack(spacing: 4) {
                Button { withAnimation(.easeOut(duration: 0.15)) { zoom = max(0.35, zoom - 0.1) } } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.plain)

                Text("\(Int((zoom * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 38)
                    .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { zoom = 0.68; pan = .zero } }

                Button { withAnimation(.easeOut(duration: 0.15)) { zoom = min(1.6, zoom + 0.1) } } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.plain)
            }
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
    }

    // MARK: Gestures & Helpers

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                if panStart == nil { panStart = pan }
                pan = CGSize(
                    width: (panStart?.width ?? 0) + value.translation.width,
                    height: (panStart?.height ?? 0) + value.translation.height
                )
            }
            .onEnded { _ in panStart = nil }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if zoomStart == nil { zoomStart = zoom }
                zoom = min(1.6, max(0.35, (zoomStart ?? 0.72) * value.magnification))
            }
            .onEnded { _ in zoomStart = nil }
    }

    private func nodeDragGesture(nodeID: String, startPos: CanvasPoint) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                let base = draggingNode?.id == nodeID ? draggingNode!.startPos : startPos
                draggingNode = (nodeID, base, value.translation)
            }
            .onEnded { value in
                if let drag = draggingNode, drag.id == nodeID {
                    layout.canvas.positions[nodeID] = CanvasPoint(
                        x: drag.startPos.x + Double(value.translation.width / zoom),
                        y: drag.startPos.y + Double(value.translation.height / zoom)
                    )
                }
                draggingNode = nil
            }
    }

    private func position(for nodeID: String, in preview: MenuContent) -> CanvasPoint {
        if let drag = draggingNode, drag.id == nodeID {
            return CanvasPoint(
                x: drag.startPos.x + Double(drag.delta.width / zoom),
                y: drag.startPos.y + Double(drag.delta.height / zoom)
            )
        }
        return layout.canvas.positions[nodeID]
            ?? StudioGraph.defaultPosition(for: nodeID, sources: preview.sources, pools: preview.pools, items: layout.items, hoverPanels: layout.hoverPanels)
    }

    private func addSource(_ kind: SourceConfig.Kind) {
        let id = "\(kind.rawValue)-\(UUID().uuidString.prefix(5).lowercased())"
        let source: SourceConfig = switch kind {
        case .cliProxy: .cliProxy(id: id, url: URL(string: "https://cliproxy.example.net")!)
        case .antigravity: .antigravity(id: id)
        case .machine: SourceConfig(id: id, kind: .machine, name: "New Machine", options: ["url": "http://localhost:9410"])
        case .cloudCredits: SourceConfig(id: id, kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"])
        default: SourceConfig(id: id, kind: kind)
        }
        _ = actions.upsertSource?(source, [:])
        selection = .source(id)
    }

    private func startWire(from nodeID: String, in preview: MenuContent) {
        let pt = outputPort(for: nodeID, in: preview)
        wiringFrom = (nodeID, pt)
        wireCursor = CGPoint(x: pt.x + 60, y: pt.y)
    }

    private func completeWire(to targetNodeID: String) {
        guard let from = wiringFrom, from.nodeID != targetNodeID else {
            wiringFrom = nil
            return
        }
        if from.nodeID.hasPrefix("pool:"), targetNodeID.hasPrefix("pool:") {
            let fromPool = String(from.nodeID.dropFirst(5))
            let toPool = String(targetNodeID.dropFirst(5))
            actions.setPoolOverflow?(fromPool, toPool)
        } else if from.nodeID.hasPrefix("item:"), targetNodeID.hasPrefix("hover:") {
            let itemID = String(from.nodeID.dropFirst(5))
            let hoverID = String(targetNodeID.dropFirst(6))
            if let idx = layout.items.firstIndex(where: { $0.id == itemID }) {
                layout.items[idx].defaultHoverID = hoverID
            }
        } else {
            _ = layout.connectWire(fromNode: from.nodeID, toNode: targetNodeID)
        }
        wiringFrom = nil
    }

    private func handleDelete() {
        guard let selection else { return }
        switch selection {
        case let .block(id):
            layout.remove(id)
        case let .menuItem(id):
            layout.removeMenuBarItem(id)
        case let .hoverPanel(id):
            layout.removeHoverPanel(id)
        case let .source(id):
            actions.deleteSource?(id)
        case let .pool(id):
            actions.deletePool?(id)
        }
        self.selection = nil
    }
}

// MARK: Canvas Node Cards

private struct DotGridBackground: View {
    let offset: CGSize
    let scale: CGFloat

    var body: some View {
        Canvas { context, size in
            let step = max(14, 24 * scale)
            let startX = offset.width.truncatingRemainder(dividingBy: step)
            let startY = offset.height.truncatingRemainder(dividingBy: step)
            var x = startX
            while x < size.width {
                var y = startY
                while y < size.height {
                    let dot = Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    context.fill(dot, with: .color(Color.primary.opacity(0.11)))
                    y += step
                }
                x += step
            }
        }
    }
}

private struct CanvasPort: View {
    let color: Color
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
                .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                .shadow(color: color.opacity(0.4), radius: 3)
        }
        .buttonStyle(.plain)
        .help("Click to wire node")
    }
}

private struct SourceCanvasCard: View {
    let source: SourceConfig
    let health: SourceHealth
    let accountCount: Int
    let selected: Bool
    let portY: CGFloat
    let onSelect: () -> Void
    let onStartWire: () -> Void
    let onEndWire: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.used)
                Text(source.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Circle().fill(statusColor).frame(width: 8, height: 8)
            }
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack {
                Text(source.kind.rawValue)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
                if accountCount > 0 {
                    Text("\(accountCount) tracked")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(width: 244)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(selected ? 0.14 : 0.07), radius: selected ? 14 : 8, y: 4)
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.used, onTap: onStartWire).offset(x: 5, y: portY - 5)
        }
        .contentShape(shape)
        .onTapGesture {
            onEndWire()
            onSelect()
        }
    }

    private var icon: String {
        switch source.kind {
        case .cliProxy: "server.rack"
        case .antigravity: "terminal"
        case .machine: "desktopcomputer"
        case .cloudCredits: "creditcard"
        default: "puzzlepiece.extension"
        }
    }

    private var statusColor: Color {
        if !source.enabled { return Color.secondary.opacity(0.35) }
        switch health {
        case .live: return Palette.used
        case .connecting: return Palette.tight
        case .failed: return Palette.out
        case .idle: return Color.secondary.opacity(0.5)
        }
    }

    private var subtitle: String {
        if case let .failed(msg) = health { return msg }
        if let url = source.url { return url.host() ?? url.absoluteString }
        if source.kind == .antigravity { return source.cliPath ?? "Local agy CLI (self-bookkeeping)" }
        return source.enabled ? "Ready" : "Paused"
    }
}

private struct PoolCanvasCard: View {
    let pool: Pool
    let content: MenuContent
    let selected: Bool
    let portY: CGFloat
    let onSelect: () -> Void
    let onStartWire: () -> Void
    let onEndWire: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(pool.short)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.used.opacity(0.15), in: Capsule())
                    .foregroundStyle(Palette.used)
                Text(pool.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text(verbatim: PoolsBlock.answer(pool, content, "outlook"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            PoolShape(pool: pool, content: content, look: .bar)
            HStack(spacing: 6) {
                Text("\(pool.accounts.count) account\(pool.accounts.count == 1 ? "" : "s")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let overflow = pool.overflow {
                    Label("→ \(overflow)", systemImage: "arrow.uturn.right")
                        .font(.caption2)
                        .foregroundStyle(Palette.tight)
                }
                Spacer()
            }
        }
        .padding(14)
        .frame(width: 244)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(selected ? 0.14 : 0.07), radius: selected ? 14 : 8, y: 4)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.used, onTap: onEndWire).offset(x: -5, y: portY - 5)
        }
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.tight, onTap: onStartWire).offset(x: 5, y: portY - 5)
        }
        .contentShape(shape)
        .onTapGesture {
            onEndWire()
            onSelect()
        }
    }
}

private struct MenuItemCanvasCard: View {
    let entry: MenuBarEntry
    let content: MenuContent
    @Binding var selection: StudioSelection?
    @Binding var activeTarget: SurfaceTarget?
    let portY: CGFloat
    let onAddColumn: () -> Void
    let onTogglePresentation: () -> Void
    let onStartWire: () -> Void
    let onEndWire: () -> Void

    @State private var activePage = 0

    var body: some View {
        let selected = selection == .menuItem(entry.id)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let clampedPage = min(max(activePage, 0), max(0, entry.columns.count - 1))
        let displayedCols: [(offset: Int, element: MenuColumn)] = if entry.presentation == .pages, !entry.columns.isEmpty {
            [(clampedPage, entry.columns[clampedPage])]
        } else {
            Array(entry.columns.enumerated())
        }
        let innerWidth = displayedCols.reduce(0.0) { $0 + max(240, $1.element.width) } + Double(max(0, displayedCols.count - 1)) * 12
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "menubar.rectangle").foregroundStyle(.secondary)
                Text(entry.name).font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: onTogglePresentation) {
                    Label(entry.presentation == .columns ? "Columns" : "Swipe Pages", systemImage: entry.presentation == .columns ? "rectangle.split.2x1" : "rectangle.stack")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button(action: onAddColumn) {
                    Image(systemName: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Add a column or page")
            }

            HStack(spacing: 4) {
                ForEach(entry.menuBar) { block in
                    StudioBlockChip(block: block, surface: .menuBar, content: content, selected: selection == .block(block.id)) {
                        selection = .block(block.id)
                        activeTarget = .menuBar(itemID: entry.id)
                    }
                }
                if entry.menuBar.isEmpty {
                    Text("Menu bar strip (click to add blocks)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .frame(minWidth: 200, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(activeTarget == .menuBar(itemID: entry.id) ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
            .onTapGesture {
                activeTarget = .menuBar(itemID: entry.id)
                selection = .menuItem(entry.id)
            }

            if entry.presentation == .pages, entry.columns.count > 1 {
                HStack(spacing: 4) {
                    ForEach(Array(entry.columns.enumerated()), id: \.element.id) { index, column in
                        Button {
                            activePage = index
                            activeTarget = .column(itemID: entry.id, columnID: column.id)
                        } label: {
                            Text(column.title?.isEmpty == false ? column.title! : "Page \(index + 1)")
                                .font(.caption2.weight(index == clampedPage ? .semibold : .regular))
                                .foregroundStyle(index == clampedPage ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(index == clampedPage ? Color.primary.opacity(0.12) : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(alignment: .top, spacing: 12) {
                ForEach(displayedCols, id: \.element.id) { index, column in
                    let colTarget = SurfaceTarget.column(itemID: entry.id, columnID: column.id)
                    VStack(alignment: .leading, spacing: 6) {
                        if entry.presentation == .columns, entry.columns.count > 1 {
                            Text(column.title?.isEmpty == false ? column.title! : "Column \(index + 1)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        let rows = BlockStack.rows(column.blocks)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.first?.id) { rowIndex, row in
                                if rowIndex > 0 { Divider().padding(.vertical, 6) }
                                HStack(alignment: .top, spacing: 4) {
                                    ForEach(row) { block in
                                        StudioBlockChip(block: block, surface: .menu, content: content, selected: selection == .block(block.id)) {
                                            selection = .block(block.id)
                                            activeTarget = colTarget
                                        }
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            if column.blocks.isEmpty {
                                Text("Empty column: click a block in the right palette to add")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity, minHeight: 60)
                            }
                        }
                        .padding(10)
                        .frame(width: CGFloat(max(240, column.width)))
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(activeTarget == colTarget ? Color.accentColor : Color.primary.opacity(0.07), lineWidth: activeTarget == colTarget ? 1.5 : 1)
                        )
                        .onTapGesture {
                            activeTarget = colTarget
                            selection = .menuItem(entry.id)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: CGFloat(innerWidth) + 28, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(selected ? 0.16 : 0.08), radius: selected ? 18 : 12, y: 6)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.used, onTap: onEndWire).offset(x: -5, y: portY - 5)
        }
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.series(1), onTap: onStartWire).offset(x: 5, y: portY - 5)
        }
        .contentShape(shape)
        .onTapGesture {
            onEndWire()
            selection = .menuItem(entry.id)
        }
    }
}

private struct HoverPanelCanvasCard: View {
    let panel: HoverPanelLayout
    let content: MenuContent
    @Binding var selection: StudioSelection?
    @Binding var activeTarget: SurfaceTarget?
    let portY: CGFloat
    let onEndWire: () -> Void

    var body: some View {
        let selected = selection == .hoverPanel(panel.id)
        let target = SurfaceTarget.hover(panelID: panel.id)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let rows = BlockStack.rows(panel.blocks)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.on.rectangle").foregroundStyle(Palette.series(1))
                Text(panel.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(panel.trigger.rawValue)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Palette.series(1))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.series(1).opacity(0.12), in: Capsule())
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.first?.id) { index, row in
                    if index > 0 { Divider().padding(.vertical, 6) }
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(row) { block in
                            StudioBlockChip(block: block, surface: .hover, content: content, selected: selection == .block(block.id)) {
                                selection = .block(block.id)
                                activeTarget = target
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if panel.blocks.isEmpty {
                    Text("Empty hover panel")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
            }
            .padding(10)
            .frame(width: CGFloat(max(240, panel.width)))
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(activeTarget == target ? Color.accentColor : Color.primary.opacity(0.07), lineWidth: activeTarget == target ? 1.5 : 1)
            )
        }
        .padding(14)
        .frame(width: CGFloat(max(240, panel.width)) + 28, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(selected ? 0.16 : 0.08), radius: selected ? 18 : 12, y: 6)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.series(1), onTap: onEndWire).offset(x: -5, y: portY - 5)
        }
        .contentShape(shape)
        .onTapGesture {
            onEndWire()
            activeTarget = target
            selection = .hoverPanel(panel.id)
        }
    }
}

private struct StudioBlockChip: View {
    let block: Block
    let surface: Surface
    let content: MenuContent
    let selected: Bool
    let onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Group {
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
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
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
                .padding(6)
            }
        }
        .allowsHitTesting(false)
        .background(shape.fill(selected ? Color.accentColor.opacity(0.12) : hovering ? Color.primary.opacity(0.05) : .clear))
        .overlay(shape.strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
        .contentShape(shape)
        .onHover { hovering = $0 }
        .onTapGesture(perform: onTap)
    }
}
