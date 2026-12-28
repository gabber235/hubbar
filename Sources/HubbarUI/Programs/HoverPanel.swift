import AppKit
import SwiftUI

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
