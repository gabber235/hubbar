import AppKit
import HubbarCore
import SwiftUI

/// The pop-up over a pool: the layout's hover blocks, every one about that pool.
public struct HoverView: View {
    let content: MenuContent
    let pool: Pool

    public init(content: MenuContent, pool: Pool) {
        self.content = content
        self.pool = pool
    }

    public var body: some View {
        BlockStack(blocks: content.layout.hover.map { $0.about(.pool(pool.id)) }, content: content)
            .padding(18)
            .frame(width: 300)
    }
}

extension Block {
    /// The same block about another pool.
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
    /// Shows the hover pop-up for `pool` beside this view while the pointer rests on it. The pop-up
    /// itself belongs to the nearest `hoverPopUpHost`, so moving to another row moves the one
    /// pop-up there and updates its values, instead of closing one and opening the next.
    func hoverPopUp(for pool: Pool?, content: MenuContent) -> some View {
        modifier(HoverPopUp(pool: pool, content: content))
    }

    /// Owns the one hover pop-up that the rows inside this view point it at.
    func hoverPopUpHost(content: MenuContent) -> some View {
        modifier(HoverPopUpHost(content: content))
    }
}

/// Where the one pop-up is, and which pool it shows. The first opening waits a moment, so a
/// pointer passing over on its way elsewhere does not flash it open; leaving waits a moment too,
/// so the pointer can cross the gap between two rows without the pop-up closing.
@MainActor @Observable
final class HoverPopUpState {
    static let openDelay = Duration.milliseconds(120)
    static let closeDelay = Duration.milliseconds(150)

    var shown = false
    private(set) var pool: String?
    private(set) var anchor: CGRect = .zero
    @ObservationIgnored private var pending: Task<Void, Never>?

    func enter(_ pool: String, at anchor: CGRect) {
        pending?.cancel()
        if shown {
            self.pool = pool
            self.anchor = anchor
        } else {
            pending = Task {
                try? await Task.sleep(for: Self.openDelay)
                guard !Task.isCancelled else { return }
                self.pool = pool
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
    @State private var state = HoverPopUpState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content view: Content) -> some View {
        let pool = state.shown ? content.pools.first { $0.id == state.pool } : nil
        view
            .coordinateSpace(.named(hostSpace))
            .environment(\.hoverPopUp, state)
            .background {
                HoverPanelAnchor(pool: pool, anchor: state.anchor, content: content, animates: !reduceMotion)
            }
            .onDisappear { state.shown = false }
    }
}

/// Places the pop-up's panel beside the menu, level with the row it is about. It sits behind the
/// host view at the same size, so a rectangle in the host's coordinate space is one in its own.
private struct HoverPanelAnchor: NSViewRepresentable {
    let pool: Pool?
    let anchor: CGRect
    let content: MenuContent
    let animates: Bool

    func makeNSView(context: Context) -> AnchorView { AnchorView() }

    func updateNSView(_ view: AnchorView, context: Context) {
        guard let pool, let window = view.window else { return view.panel.hide(animated: animates) }
        let row = window.convertToScreen(view.convert(anchor, to: nil))
        view.panel.show(HoverView(content: content, pool: pool), level: row.midY, beside: window.frame, animated: animates)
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

/// The pop-up as a borderless panel of its own, rather than a popover, so moving it to another
/// row and growing or shrinking it to the new pool's blocks can glide instead of jump.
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
            frame.origin.x = max(frame.minX, screen.minX + Self.gap)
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
    let pool: Pool?
    let content: MenuContent
    @Environment(\.hoverPopUp) private var state
    @State private var frame: CGRect = .zero

    func body(content view: Content) -> some View {
        if let pool, let state, !content.layout.hover.isEmpty {
            view
                .contentShape(Rectangle())
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(hostSpace)) } action: { frame = $0 }
                .onHover { inside in
                    if inside {
                        state.enter(pool.id, at: frame)
                    } else {
                        state.leave()
                    }
                }
        } else {
            view
        }
    }
}
