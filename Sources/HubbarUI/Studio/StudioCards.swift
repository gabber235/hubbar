import HubbarCore
import SwiftUI

// The canvas's boxes, apart from the menu card and the budget card, and the parts they share.

/// A dot on a card's edge. Output dots start a wire when dragged; input dots only show where wires
/// arrive.
struct CanvasPort: View {
    let color: Color
    var wire: WirePort?
    @State private var hovering = false

    var body: some View {
        let dot = Circle()
            .fill(color)
            .frame(width: 12, height: 12)
            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
            .shadow(color: color.opacity(0.4), radius: 3)
            .scaleEffect(hovering ? 1.35 : 1)
            .animation(.easeOut(duration: 0.12), value: hovering)
        if let wire {
            dot
                .padding(6)
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .canvasDrag(minimum: 2, wire.drag)
                .help("Drag to another box to link it")
                .findable("wire-out")
                .padding(-6)
        } else {
            dot.allowsHitTesting(false)
        }
    }
}

/// What a card needs to start a wire from its output dot and to show whether a wire being dragged
/// over it would link.
struct WirePort {
    let drag: CanvasDragHandler
    /// While a wire hovers this card: success when it would link, failure with the reason when it
    /// would not. Nil when no wire is over the card.
    var hoverVerdict: Result<Void, StudioRefusal>?
}

extension View {
    func wireTarget(_ wire: WirePort) -> some View {
        overlay {
            if let verdict = wire.hoverVerdict {
                let ok = if case .success = verdict { true } else { false }
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(ok ? Palette.used : Palette.out, style: StrokeStyle(lineWidth: 3, dash: ok ? [] : [6, 4]))
                    .padding(-4)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct SourceCanvasCard: View {
    let source: SourceConfig
    let health: SourceHealth
    let accountCount: Int
    /// The machine's last reading, for a machine source.
    var machine: MachineState? = nil
    /// How old the numbers are, shown while the source can't be read.
    var stale: String? = nil
    let selected: Bool
    let portY: CGFloat
    let onSelect: () -> Void
    let wire: WirePort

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
            if source.enabled, let message = health.errorMessage {
                VStack(alignment: .leading, spacing: 3) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Palette.out)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let stale {
                        Text(stale).foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            } else {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack {
                Text(source.kind.rawValue)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
                if let snapshot = machine?.snapshot {
                    HStack(spacing: 8) {
                        Text(verbatim: "CPU \(snapshot.cpuPercent.percent)")
                        if let disk = snapshot.fullestDisk {
                            Text(verbatim: "Disk \(disk.usedPercent.percent)")
                                .foregroundStyle(disk.tone == .plain ? .secondary : disk.tone.text)
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                } else if accountCount > 0 {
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
        .compositingGroup()
        .shadow(color: .black.opacity(selected ? 0.14 : 0.07), radius: selected ? 14 : 8, y: 4)
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.used, wire: wire).offset(x: 5, y: portY - 5)
        }
        .wireTarget(wire)
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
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
        if let url = source.url { return url.host() ?? url.absoluteString }
        if source.kind == .antigravity { return source.cliPath ?? "Local agy CLI (self-bookkeeping)" }
        return source.enabled ? "Ready" : "Paused"
    }
}

struct PoolCanvasCard: View {
    let pool: Pool
    let content: MenuContent
    let selected: Bool
    let portY: CGFloat
    let onSelect: () -> Void
    let wire: WirePort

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
                Text(verbatim: content.answer(pool))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            PoolMeter(pool: pool, content: content, height: 5).frame(width: 64)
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
        .compositingGroup()
        .shadow(color: .black.opacity(selected ? 0.14 : 0.07), radius: selected ? 14 : 8, y: 4)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.used).offset(x: -5, y: portY - 5)
        }
        .overlay(alignment: .topTrailing) {
            CanvasPort(color: Palette.tight, wire: wire).offset(x: 5, y: portY - 5)
        }
        .wireTarget(wire)
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
    }
}

struct HoverPanelCanvasCard: View {
    let panel: HoverPanelLayout
    let content: MenuContent
    @Binding var selection: StudioSelection?
    @Binding var activeTarget: SurfaceTarget?
    let drag: StudioBlockDrag?
    let highlightedTarget: SurfaceTarget?
    let dragCallbacks: StudioDragCallbacks
    let rootSpace: String
    let portY: CGFloat
    let wire: WirePort

    var body: some View {
        let selected = selection == .hoverPanel(panel.id)
        let target = SurfaceTarget.hover(panelID: panel.id)
        let isDropHover = highlightedTarget == target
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
                                selection = .block(block.id)
                                activeTarget = target
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if panel.blocks.isEmpty {
                    Text("Drop blocks here")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
            }
            .padding(10)
            .frame(width: CGFloat(max(240, panel.width)))
            .background(
                (isDropHover ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.03)),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        (isDropHover || activeTarget == target) ? Color.accentColor : Color.primary.opacity(0.07),
                        lineWidth: (isDropHover || activeTarget == target) ? 1.5 : 1
                    )
            )
            .reportTargetFrame(target, in: rootSpace)
        }
        .padding(14)
        .frame(width: CGFloat(max(240, panel.width)) + 28, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: selected ? 2 : 1))
        .compositingGroup()
        .shadow(color: .black.opacity(selected ? 0.16 : 0.08), radius: selected ? 18 : 12, y: 6)
        .overlay(alignment: .topLeading) {
            CanvasPort(color: Palette.series(1)).offset(x: -5, y: portY - 5)
        }
        .wireTarget(wire)
        .contentShape(shape)
        .onTapGesture {
            activeTarget = target
            selection = .hoverPanel(panel.id)
        }
    }
}

struct StudioBlockChip: View {
    let block: Block
    let target: SurfaceTarget
    let content: MenuContent
    let selected: Bool
    let lifted: Bool
    /// The block being dragged, kept hidden and folded where it was so its drag gesture lives on.
    var held = false
    let rootSpace: String
    let dragCallbacks: StudioDragCallbacks
    let onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let surface = target.surface
        Group {
            if surface == .menuBar {
                BlockFace(block: block, surface: surface, content: content)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
            } else {
                BlockFace(block: block, surface: surface, content: content)
                    .padding(6)
            }
        }
        .allowsHitTesting(false)
        .opacity(lifted ? 0 : 1)
        .background(
            shape.fill(
                lifted ? Color.accentColor.opacity(0.08)
                    : selected ? Color.accentColor.opacity(0.12)
                    : hovering ? Color.primary.opacity(0.05) : .clear
            )
        )
        .overlay {
            if lifted {
                shape.strokeBorder(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            } else if selected {
                shape.strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .contentShape(shape)
        .onHover { hovering = $0 }
        .onTapGesture(perform: onTap)
        .studioBlockDrag(.existing(id: block.id, origin: target), space: rootSpace, callbacks: dragCallbacks)
        .frame(width: held ? 0 : nil, height: held ? 0 : nil)
        .clipped()
        .opacity(held ? 0 : 1)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: StudioBlockFramesKey.self, value: [block.id: geometry.frame(in: .named(rootSpace))])
            }
        }
    }
}

extension View {
    func reportTargetFrame(_ target: SurfaceTarget, in space: String) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: StudioTargetFramesKey.self, value: [target: geometry.frame(in: .named(space))])
            }
        }
    }
}
