import AppKit
import HubbarCore
import SwiftUI

/// The pop-up over a hovered pool, machine, or cloud credit row: draws the assigned
/// `HoverPanelLayout` with every block bound to that subject.
public struct HoverView: View {
    let content: MenuContent
    let subject: Block.Subject
    let panel: HoverPanelLayout?

    public init(content: MenuContent, pool: Pool, panel: HoverPanelLayout? = nil) {
        self.content = content
        self.subject = .pool(pool.id)
        self.panel = panel
    }

    public init(content: MenuContent, subject: Block.Subject, panel: HoverPanelLayout? = nil) {
        self.content = content
        self.subject = subject
        self.panel = panel
    }

    public var body: some View {
        let resolved = panel ?? content.layout.hoverPanel(trigger: subject.hoverTrigger)
        let blocks = resolved?.blocks ?? content.layout.hover
        let width = CGFloat(resolved?.width ?? 300)
        BlockStack(blocks: blocks.map { $0.about(subject) }, content: content)
            .padding(18)
            .frame(width: width)
    }
}

extension Block.Subject {
    var hoverTrigger: HoverPanelLayout.Trigger {
        switch self {
        case .inUse, .pool: .pool
        case .machine: .machine
        case .creditAccount: .creditAccount
        }
    }
}

extension Block {
    /// The same block about another subject.
    func about(_ subject: Subject) -> Block {
        var block = self
        block.subject = subject
        return block
    }

    /// The same block at another width.
    func sized(_ width: Width) -> Block {
        var block = self
        block.width = width
        return block
    }
}

extension View {
    /// Shows the hover pop-up for `pool` beside this view while the pointer rests on it. An
    /// optional `panelID` picks a specific named `HoverPanelLayout`; otherwise the menu's default
    /// hover panel is used.
    func hoverPopUp(for pool: Pool?, content: MenuContent, panelID: String? = nil) -> some View {
        modifier(HoverPopUp(subject: pool.map { .pool($0.id) }, content: content, panelID: panelID))
    }

    /// Shows the hover pop-up for any `Block.Subject` (pool, machine, or cloud credit source).
    func hoverPopUp(for subject: Block.Subject?, content: MenuContent, panelID: String? = nil) -> some View {
        modifier(HoverPopUp(subject: subject, content: content, panelID: panelID))
    }

    /// Owns the one hover pop-up that the rows inside this view point it at.
    func hoverPopUpHost(content: MenuContent, defaultPanelID: String? = nil) -> some View {
        modifier(HoverPopUpHost(content: content, defaultPanelID: defaultPanelID))
    }
}

/// Where the one pop-up is, and which subject and named hover panel it shows.
@MainActor @Observable
final class HoverPopUpState {
    static let openDelay = Duration.milliseconds(120)
    static let closeDelay = Duration.milliseconds(150)

    var shown = false
    var defaultPanelID: String?
    private(set) var subject: Block.Subject?
    private(set) var panelID: String?
    private(set) var anchor: CGRect = .zero
    @ObservationIgnored private var pending: Task<Void, Never>?

    func enter(_ subject: Block.Subject, panelID: String?, at anchor: CGRect) {
        pending?.cancel()
        if shown {
            self.subject = subject
            self.panelID = panelID
            self.anchor = anchor
        } else {
            pending = Task {
                try? await Task.sleep(for: Self.openDelay)
                guard !Task.isCancelled else { return }
                self.subject = subject
                self.panelID = panelID
                self.anchor = anchor
                self.shown = true
            }
        }
    }

    func leave() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: Self.closeDelay)
            guard !Task.isCancelled else { return }
            self.shown = false
        }
    }
}

extension EnvironmentValues {
    @Entry var hoverPopUp: HoverPopUpState?
}

private let hostSpace = "hoverPopUpHost"

private struct HoverPopUpHost: ViewModifier {
    let content: MenuContent
    let defaultPanelID: String?
    @State private var state = HoverPopUpState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content view: Content) -> some View {
        let activeSubject = state.shown ? resolvedSubject(state.subject) : nil
        let trigger = activeSubject?.hoverTrigger ?? .pool
        let panel = content.layout.hoverPanel(id: state.panelID, fallbackID: defaultPanelID, trigger: trigger)
        view
            .coordinateSpace(.named(hostSpace))
            .environment(\.hoverPopUp, state)
            .onAppear { state.defaultPanelID = defaultPanelID }
            .onChange(of: defaultPanelID) { _, newValue in state.defaultPanelID = newValue }
            .background {
                HoverPanelAnchor(subject: activeSubject, panel: panel, anchor: state.anchor, content: content, animates: !reduceMotion)
            }
            .onDisappear { state.shown = false }
    }

    private func resolvedSubject(_ subject: Block.Subject?) -> Block.Subject? {
        guard let subject else { return nil }
        switch subject {
        case .inUse:
            return content.pool(.inUse).map { .pool($0.id) }
        case let .pool(id):
            return content.pools.contains { $0.id == id } ? subject : nil
        case let .machine(id):
            return content.machines.contains { $0.id == id } ? subject : nil
        case let .creditAccount(id):
            return content.credits.contains { $0.sourceID == id } ? subject : nil
        }
    }
}

private struct HoverPanelAnchor: NSViewRepresentable {
    let subject: Block.Subject?
    let panel: HoverPanelLayout?
    let anchor: CGRect
    let content: MenuContent
    let animates: Bool

    func makeNSView(context: Context) -> AnchorView { AnchorView() }

    func updateNSView(_ view: AnchorView, context: Context) {
        guard let subject, let panel, !panel.blocks.isEmpty, let window = view.window else {
            return view.panel.hide(animated: animates)
        }
        let row = window.convertToScreen(view.convert(anchor, to: nil))
        view.panel.show(HoverView(content: content, subject: subject, panel: panel), level: row.midY, beside: window.frame, animated: animates)
    }

    static func dismantleNSView(_ view: AnchorView, coordinator: ()) {
        view.panel.hide(animated: false)
    }

    final class AnchorView: NSView {
        let panel = HoverPanel()
        override var isFlipped: Bool { true }
        override func viewDidMoveToWindow() {
            if window == nil { panel.hide(animated: false) }
        }
    }
}

@MainActor
final class HoverPanel {
    private let host = NSHostingView(rootView: AnyView(EmptyView()))
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.contentView = host
        return panel
    }()
    private var visible = false
    static let gap: CGFloat = 8
    static let duration = 0.28

    func show(_ view: HoverView, level: CGFloat, beside menu: CGRect, animated: Bool) {
        host.rootView = AnyView(view
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1)) }
            .frame(maxHeight: .infinity, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 12)))
        let size = host.fittingSize
        var frame = CGRect(x: menu.minX - Self.gap - size.width, y: level - size.height / 2, width: size.width, height: size.height)
        if let screen = (NSScreen.screens.first { $0.frame.intersects(menu) } ?? NSScreen.main)?.visibleFrame {
            frame.origin.y = min(max(frame.minY, screen.minY + Self.gap), screen.maxY - Self.gap - frame.height)
            if frame.minX < screen.minX + Self.gap {
                // Flip to the right side of the menu when there is not enough room on the left.
                frame.origin.x = min(menu.maxX + Self.gap, screen.maxX - Self.gap - frame.width)
            }
        }
        guard frame != panel.frame || !visible else { return }
        if !visible {
            visible = true
            panel.setFrame(frame, display: true)
            panel.alphaValue = 0
            panel.orderFront(nil)
            animate(animated, duration: 0.15) { self.panel.animator().alphaValue = 1 }
        } else {
            animate(animated, duration: Self.duration) {
                self.panel.animator().setFrame(frame, display: true)
                self.panel.animator().alphaValue = 1
            }
        }
    }

    func hide(animated: Bool) {
        guard visible else { return }
        visible = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.12 : 0
            panel.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in if !self.visible { self.panel.orderOut(nil) } }
        }
    }

    private func animate(_ animated: Bool, duration: Double, _ changes: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? duration : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            changes()
        }
    }
}

private struct HoverPopUp: ViewModifier {
    let subject: Block.Subject?
    let content: MenuContent
    let panelID: String?
    @Environment(\.hoverPopUp) private var state
    @State private var frame: CGRect = .zero

    func body(content view: Content) -> some View {
        let trigger = subject?.hoverTrigger ?? .pool
        let panel = content.layout.hoverPanel(id: panelID, fallbackID: state?.defaultPanelID, trigger: trigger)
        if let subject, let state, let panel, !panel.blocks.isEmpty {
            view
                .contentShape(Rectangle())
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(hostSpace)) } action: { frame = $0 }
                .onHover { inside in
                    if inside {
                        state.enter(subject, panelID: panelID, at: frame)
                    } else {
                        state.leave()
                    }
                }
        } else {
            view
        }
    }
}
