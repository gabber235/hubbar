import SwiftUI

/// The controls under every menu, each with its shortcut.
struct MenuFooter: View {
    /// What it takes under what the menu shows.
    static let height: CGFloat = 44

    let lookInto: () -> Void
    let refresh: () -> Void
    let quit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider().padding(.horizontal, Scale.block)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                buttons(hints: true)
                buttons(hints: false)
            }
            .buttonStyle(QuietButtonStyle())
            // The words line up with the numbers above; the highlight reaches past them.
            .padding(.horizontal, Scale.block - 8)
            Spacer(minLength: 0)
        }
        .frame(height: Self.height)
    }

    private func buttons(hints: Bool) -> some View {
        HStack(spacing: 2) {
            Button(action: lookInto) { label("Look Into", hints ? .lookInto : nil) }.help("See why this menu shows what it does, and change it  \(MenuKey.lookInto.chord.mark)")
            Button(action: refresh) { label("Refresh", hints ? .refresh : nil) }.help("Read everything now  \(MenuKey.refresh.chord.mark)")
            Spacer(minLength: Scale.gap)
            Button(action: quit) { label("Quit", hints ? .quit : nil) }.help("Quit hubbar  \(MenuKey.quit.chord.mark)")
        }
    }

    private func label(_ title: LocalizedStringKey, _ key: MenuKey?) -> some View {
        HStack(spacing: 6) {
            Text(title)
            if let key { Text(verbatim: key.chord.mark).font(Scale.small).foregroundStyle(Palette.caption).accessibilityHidden(true) }
        }
        .font(Scale.body)
        .lineLimit(1)
        .fixedSize()
    }
}

/// Lit under the pointer like a menu item.
private struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration)
    }

    private struct Label: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(configuration.isPressed ? 0.14 : hovering ? 0.08 : 0)))
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { hovering = inside }
                }
        }
    }
}
