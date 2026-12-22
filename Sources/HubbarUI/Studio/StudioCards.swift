import HubbarCore
import SwiftUI

// The canvas's boxes, apart from the menu card and the budget card, and the parts they share.

/// A dot on a card's edge: a full one where a wire starts, an open one where wires arrive. Dragging
/// a full one pulls a new wire out of it.
struct CanvasPort: View {
    var color: Color = Palette.used
    var wire: WirePort?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let wire {
            Circle()
                .fill(color)
                .overlay(Circle().strokeBorder(Ground.card, lineWidth: 2))
                .overlay { if hovering { Circle().stroke(color.opacity(0.35), lineWidth: 5) } }
                .frame(width: 13, height: 13)
                .scaleEffect(hovering ? 1.25 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
                .padding(7)
                .contentShape(Circle())
                .onHover { hovering = $0 }
                .canvasDrag(minimum: 2, wire.drag)
                .help("Drag to another box to link it")
                .findable("wire-out")
                .padding(-7)
        } else {
            Circle()
                .fill(Ground.card)
                .overlay(Circle().strokeBorder(color, lineWidth: 2.5))
                .frame(width: 11, height: 11)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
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
    /// The dots on a card's edges, and the ring that says whether a wire dropped here would link.
    func ports(in arriving: Color? = nil, out leaving: Color? = nil, at y: CGFloat, _ wire: WirePort) -> some View {
        overlay(alignment: .topLeading) {
            if let arriving { CanvasPort(color: arriving).offset(x: -5.5, y: y - 5.5) }
        }
        .overlay(alignment: .topTrailing) {
            if let leaving { CanvasPort(color: leaving, wire: wire).offset(x: 6.5, y: y - 6.5) }
        }
        .overlay {
            if let verdict = wire.hoverVerdict {
                let ok = if case .success = verdict { true } else { false }
                Corner.shape(Corner.card + 4)
                    .strokeBorder(ok ? Palette.used : Palette.out, style: StrokeStyle(lineWidth: 3, dash: ok ? [] : [6, 4]))
                    .padding(-4)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            // Why it would not link, where the person is looking.
            if case let .failure(refusal)? = wire.hoverVerdict {
                Text(refusal.message)
                    .font(Scale.body.weight(.medium))
                    .foregroundStyle(Palette.out)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(width: 244, alignment: .leading)
                    .studioPanel(corner: Corner.group)
                    .alignmentGuide(.top) { $0[.bottom] + 10 }
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Where numbers come from: a hub, a machine or a credit balance, with the one number that sums it
/// up. A source that works says nothing more; one that does not says why.
struct SourceCanvasCard: View {
    let source: SourceConfig
    let health: SourceHealth
    let accountCount: Int
    /// The machine's last reading, for a machine source.
    var machine: MachineState? = nil
    /// The balance, for a credits source.
    var credit: CreditSnapshot? = nil
    /// How old the numbers are, shown while the source can't be read.
    var stale: String? = nil
    let selected: Bool
    let portY: CGFloat
    let onSelect: () -> Void
    let wire: WirePort

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(.symbol(source.kind.symbol), source.displayName, caption: fact, open: onSelect) {
                if !source.enabled {
                    StatusWord(text: "Off")
                } else if problem != nil {
                    Image(systemName: "exclamationmark.triangle.fill").font(Scale.body).foregroundStyle(Palette.out).accessibilityHidden(true)
                }
            }
            if let problem {
                Text(problem)
                    .font(Scale.small)
                    .foregroundStyle(Palette.out)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 244)
        .opacity(source.enabled ? 1 : 0.6)
        .cardFace(selected: selected)
        .ports(out: Palette.used, at: portY, wire)
        .onTapGesture(perform: onSelect)
        .help(source.url?.host() ?? source.kind.word)
    }

    private var problem: String? { source.enabled ? health.errorMessage : nil }

    /// The one line under the name.
    private var fact: Text {
        if !source.enabled { return Text(source.kind.word) }
        if problem != nil { return Text(stale ?? source.kind.word) }
        if let snapshot = machine?.snapshot {
            let cpu = Text("\(strong(snapshot.cpuPercent.percent)) CPU")
            guard let disk = snapshot.fullestDisk else { return cpu }
            let used = Text(verbatim: "\(disk.usedPercent.percent) disk")
            return Text("\(cpu), \(disk.tone == .plain ? used : used.foregroundStyle(disk.tone.text).fontWeight(.semibold))")
        }
        if let credit {
            guard let left = credit.remainingDollars else { return Text("\(strong(credit.spent30dDollars.dollars)) in 30 days") }
            let days = credit.runwayDays.map { ", \(Int($0.rounded())) days" } ?? ""
            return Text("\(strong(left.dollars)) left\(days)")
        }
        if accountCount > 0 { return Text("\(strong("\(accountCount)")) account\(accountCount == 1 ? "" : "s")") }
        if health == .connecting { return Text("Connecting") }
        return Text([.cliProxy, .antigravity].contains(source.kind) ? "No accounts" : source.kind.word)
    }

    private func strong(_ text: String) -> Text {
        Text(verbatim: text).fontWeight(.semibold).foregroundStyle(.primary)
    }
}

extension SourceConfig.Kind {
    /// What a person calls it.
    var word: String {
        switch self {
        case .cliProxy: "Hub"
        case .antigravity: "Antigravity"
        case .machine: "Machine"
        case .cloudCredits: "Credits"
        default: "Made by a newer hubbar"
        }
    }

    var symbol: String {
        switch self {
        case .cliProxy: "server.rack"
        case .antigravity: "terminal"
        case .machine: "desktopcomputer"
        case .cloudCredits: "creditcard"
        default: "puzzlepiece.extension"
        }
    }
}

/// How much of one account or step is used, and what that comes to.
struct PoolLine: View {
    let pool: Pool
    let content: MenuContent

    var body: some View {
        HStack(spacing: 10) {
            PoolMeter(pool: pool, content: content)
            Text(verbatim: content.answer(pool))
                .font(Scale.body.weight(.semibold))
                .foregroundStyle(content.answerTone(pool).text)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

extension MenuContent {
    /// Red when it is out before the reset, quiet while there is no answer yet.
    func answerTone(_ pool: Pool) -> Reading.Tone {
        if holdOnBudget(pool)?.isFull == true { return .out }
        let balances = Dictionary(credits.compactMap { credit in credit.remainingDollars.map { (credit.sourceID, $0) } }) { first, _ in first }
        return switch BudgetStanding.of(pool, pools: pools, outlooks: outlooks, credits: balances) {
        case .learning: .quiet
        case .runsOut: .out
        case .spare, .creditsLeft, .creditsPay: .plain
        }
    }
}

/// An account in no budget, drawn like a budget that holds only it.
struct PoolCanvasCard: View {
    let pool: Pool
    let content: MenuContent
    let selected: Bool
    let portY: CGFloat
    let onSelect: () -> Void
    let wire: WirePort

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(.letters(pool.short), pool.name, caption: Text("Not in a budget"), open: onSelect)
            PoolLine(pool: pool, content: content)
        }
        .padding(14)
        .frame(width: BudgetCanvasCard.closedWidth)
        .cardFace(selected: selected)
        .ports(in: Palette.used, out: Palette.used, at: portY, wire)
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
    /// Opens the block library to add at the end of the panel, at a point in the root space.
    var openLibrary: (StudioBlockDrag.DropTarget, CGPoint) -> Void = { _, _ in }

    var body: some View {
        let target = SurfaceTarget.hover(panelID: panel.id)
        let rows = BlockStack.rows(panel.blocks)

        VStack(alignment: .leading, spacing: 12) {
            CardHeader(.symbol("rectangle.on.rectangle"), panel.name, caption: Text(panel.trigger.words), open: select)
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
                    EmptySurface(rootSpace: rootSpace) { point in
                        activeTarget = target
                        openLibrary(StudioBlockDrag.DropTarget(target: target, index: 0), point)
                    }
                }
            }
            .padding(10)
            .frame(width: CGFloat(max(240, panel.width)))
            .dropWell(hot: highlightedTarget == target, active: activeTarget == target)
            .reportTargetFrame(target, in: rootSpace)
        }
        .padding(14)
        .frame(width: CGFloat(max(240, panel.width)) + 28, alignment: .leading)
        .cardFace(selected: selection == .hoverPanel(panel.id))
        .ports(in: Palette.series(3), at: portY, wire)
        .onTapGesture(perform: select)
    }

    private func select() {
        activeTarget = .hover(panelID: panel.id)
        selection = .hoverPanel(panel.id)
    }
}

extension HoverPanelLayout.Trigger {
    /// When the panel opens.
    var words: String {
        switch self {
        case .pool: "Opens over a budget"
        case .machine: "Opens over a machine"
        case .creditAccount: "Opens over credits"
        case .custom: "Opens where you pick it"
        }
    }
}

/// A column or panel with nothing in it yet: one big button that adds the first block.
struct EmptySurface: View {
    let rootSpace: String
    /// Called with the button's bottom left in the root space.
    let add: (CGPoint) -> Void
    @State private var frame = CGRect.zero

    var body: some View {
        Button { add(CGPoint(x: frame.minX, y: frame.maxY)) } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 17, weight: .medium))
                Text("Add a block").font(Scale.body.weight(.medium))
            }
            .frame(maxWidth: .infinity, minHeight: 110)
        }
        .buttonStyle(.studio(.quiet, fills: true))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(rootSpace)) } action: { frame = $0 }
        .help("Pick a block, or drop one here")
        .accessibilityLabel("Add a block here")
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
        let shape = Corner.shape(8)
        let surface = target.surface
        Group {
            if !BlockView.shows(block, content, on: surface) {
                NoNumbers(block: block, surface: surface).padding(6)
            } else if surface == .menuBar {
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onTap)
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

/// A block that has nothing to show right now: what it is, and why its place is empty.
struct NoNumbers: View {
    let block: Block
    let surface: Surface

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: block.face.symbol).frame(width: 16)
            Text(block.face.title).lineLimit(1)
            if surface != .menuBar {
                Spacer(minLength: 6)
                Text(Self.reason(block)).font(Scale.small).lineLimit(1)
            }
        }
        .font(Scale.body)
        .foregroundStyle(Palette.caption)
        .frame(maxWidth: surface == .menuBar ? nil : .infinity, alignment: .leading)
    }

    /// Saved resets stay out of the menu while there are none; anything else waits for its source.
    static func reason(_ block: Block) -> String {
        block.shows.first?.metric == .savedResets ? "None saved now" : "No numbers yet"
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
