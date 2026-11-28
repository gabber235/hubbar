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
        VStack(alignment: .leading, spacing: 12) {
            ForEach(content.layout.hover) { block in
                BlockView(block: block.about(.pool(pool.id)), content: content)
            }
        }
        .padding(14)
        .frame(width: 260)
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
                        pending = Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            if !Task.isCancelled { shown = true }
                        }
                    } else {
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
