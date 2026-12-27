import AppKit
import HubbarCore
import SwiftUI

/// The pop-up over a hovered budget, machine, or credit account: its panel's blocks about the
/// hovered one. Lists and sums stay as they are; a block about another kind of thing has nothing
/// to say here and is left out.
public struct HoverView: View {
    let content: MenuContent
    let subject: Block.Subject
    let panel: HoverPanelLayout?

    public init(content: MenuContent, pool: Pool, panel: HoverPanelLayout? = nil) {
        self.init(content: content, subject: .pool(pool.id), panel: panel)
    }

    public init(content: MenuContent, subject: Block.Subject, panel: HoverPanelLayout? = nil) {
        self.content = content
        self.subject = subject
        self.panel = panel ?? subject.topic.flatMap { content.layout.hoverPanel(about: $0) }
    }

    public var body: some View {
        BlockStack(blocks: (panel?.blocks ?? []).compactMap { $0.hovering(subject) }, content: content)
            .padding(Scale.block)
            .frame(width: CGFloat(panel?.width ?? 300))
    }
}

extension Block {
    /// The block in a panel over `subject`, or nil when it says nothing about it.
    func hovering(_ subject: Subject) -> Block? {
        switch self.subject {
        case .each, .all: return self
        case .follow, .one, .unknown:
            guard self.subject.topic == subject.topic else { return nil }
            var block = self
            block.subject = subject
            return block
        }
    }
}

extension View {
    /// Shows the hover pop-up for a budget, machine or credit account beside this view while the
    /// pointer rests on it. `panelID` picks a panel by name; without one, or when that one is about
    /// something else, the menu's own or the layout's panel for this kind of row opens.
    func hoverPopUp(for subject: Block.Subject?, content: MenuContent, panelID: String? = nil) -> some View {
        modifier(HoverPopUp(subject: subject, content: content, panelID: panelID))
    }

    /// A row of a menu's list: pointing at it or going to it with the arrows shows its pop-up, and
    /// Return or a right click opens it in the studio.
    func menuListRow(_ id: String, about subject: Block.Subject?, content: MenuContent, panelID: String?) -> some View {
        modifier(MenuListRow(id: id, subject: subject, content: content, panelID: panelID))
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

    /// Shows it at once, for the keyboard, which goes from row to row on purpose.
    func show(_ subject: Block.Subject, panelID: String?, at anchor: CGRect) {
        pending?.cancel()
        (self.subject, self.panelID, self.anchor, shown) = (subject, panelID, anchor, true)
    }

    func hide() {
        pending?.cancel()
        shown = false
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

/// The space rows and the pop-up beside them are measured in.
let hoverHostSpace = "hoverPopUpHost"

private struct HoverPopUpHost: ViewModifier {
    let content: MenuContent
    let defaultPanelID: String?
    @State private var state = HoverPopUpState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content view: Content) -> some View {
        let subject = state.shown ? state.subject.flatMap { content.entities($0).isEmpty ? nil : $0 } : nil
        let panel = subject?.topic.flatMap { content.layout.hoverPanel(about: $0, picked: [state.panelID, defaultPanelID]) }
        view
            .coordinateSpace(.named(hoverHostSpace))
            .environment(\.hoverPopUp, state)
            .onAppear { state.defaultPanelID = defaultPanelID }
            .onChange(of: defaultPanelID) { _, newValue in state.defaultPanelID = newValue }
            .background {
                HoverPanelAnchor(subject: subject, panel: panel, anchor: state.anchor, content: content, animates: !reduceMotion)
            }
            .onDisappear { state.shown = false }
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
        view.panel.show(AnyView(HoverView(content: content, subject: subject, panel: panel)), level: row.midY, beside: window.frame, animated: animates)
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

    /// Gliding to the next row suits panels that look alike. Others are put in place at once, since
    /// every step of a glide lays the whole panel out again.
    func show(_ view: AnyView, level: CGFloat, beside menu: CGRect, animated: Bool, glides: Bool = true) {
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
        } else if !glides {
            panel.setFrame(frame, display: true)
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
    @Environment(\.menuRows) private var rows
    @State private var frame: CGRect = .zero

    func body(content view: Content) -> some View {
        let panel = subject?.topic.flatMap { content.layout.hoverPanel(about: $0, picked: [panelID, state?.defaultPanelID]) }
        if let subject, let state, let panel, !panel.blocks.isEmpty {
            view
                .contentShape(Rectangle())
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(hoverHostSpace)) } action: { frame = $0 }
                .onHover { inside in
                    if inside {
                        rows?.letGo()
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

private struct MenuListRow: ViewModifier {
    let id: String
    let subject: Block.Subject?
    let content: MenuContent
    let panelID: String?
    @Environment(\.hoverPopUp) private var state
    @Environment(\.menuRows) private var rows
    @State private var frame: CGRect = .zero

    func body(content view: Content) -> some View {
        let row = view.hoverPopUp(for: subject, content: content, panelID: panelID)
        // Only in an open menu: on the studio's cards the rows are part of the card.
        if let rows { reachable(row, rows) } else { row }
    }

    private func reachable(_ row: some View, _ rows: MenuRows) -> some View {
        let box = subject?.studioBox
        return row
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(hoverHostSpace)) } action: { frame = $0 }
            .menuRow(id) { shows in
                guard let state else { return }
                if shows, let subject { state.show(subject, panelID: panelID, at: frame) } else { state.hide() }
            } open: {
                rows.openInStudio?(box)
            }
            .contextMenu {
                if rows.openInStudio != nil { Button("Show in the studio") { rows.openInStudio?(box) } }
            }
    }
}
