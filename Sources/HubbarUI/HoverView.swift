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
    /// Opens the hover pop-up for `pool` beside this view while the pointer rests on it. A short
    /// delay keeps it from flashing open while the pointer passes over on its way elsewhere.
    func hoverPopUp(for pool: Pool?, content: MenuContent) -> some View {
        modifier(HoverPopUp(pool: pool, content: content))
    }
}

/// How quickly pop-ups open. The first waits a moment, so a pointer passing over on its way
/// elsewhere does not flash one open. Once one has been open, the next opens at once, the way
/// macOS tooltips do, so moving down the list of pools feels immediate.
@MainActor
enum HoverWarmth {
    static let delay = Duration.milliseconds(120)
    static let warmFor: TimeInterval = 0.6
    static var lastClosed: Date?

    static var isWarm: Bool {
        lastClosed.map { Date.now.timeIntervalSince($0) < warmFor } ?? false
    }
}

private struct HoverPopUp: ViewModifier {
    let pool: Pool?
    let content: MenuContent
    @State private var shown = false
    @State private var pending: Task<Void, Never>?

    func body(content view: Content) -> some View {
        if let pool, !content.layout.hover.isEmpty {
            view
                .contentShape(Rectangle())
                .onHover { inside in
                    pending?.cancel()
                    if inside {
                        if HoverWarmth.isWarm {
                            shown = true
                        } else {
                            pending = Task {
                                try? await Task.sleep(for: HoverWarmth.delay)
                                if !Task.isCancelled { shown = true }
                            }
                        }
                    } else {
                        if shown { HoverWarmth.lastClosed = .now }
                        shown = false
                    }
                }
                .popover(isPresented: $shown, arrowEdge: .leading) {
                    HoverView(content: content, pool: pool)
                }
        } else {
            view
        }
    }
}
