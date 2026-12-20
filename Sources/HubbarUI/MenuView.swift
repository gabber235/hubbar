import AppKit
import HubbarCore
import SwiftUI

/// The menu popover for one `MenuBarEntry`: supports single-column classic menus, side-by-side
/// multi-column wide dashboard panes, and swipeable/tabbed multi-page panes.
public struct MenuView: View {
    let entry: MenuBarEntry
    let content: MenuContent
    /// Optional height cap (used by live macOS menu bar popovers so tall menus scroll instead of
    /// clipping off-screen). Nil in offscreen stills so full content draws at its natural height.
    let maxHeight: CGFloat?
    /// Opens the unified studio window (optionally focusing a source when a problem is clicked).
    let openStudio: (() -> Void)?
    @State private var activePage = 0
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    /// The id of the window that holds the unified studio canvas.
    public static let settingsWindow = "settings"

    public init(content: MenuContent, entry: MenuBarEntry? = nil, maxHeight: CGFloat? = nil, openConnection: (() -> Void)? = nil) {
        self.content = content
        self.entry = entry ?? content.layout.items.first ?? MenuBarEntry(id: "main", name: "Main")
        self.maxHeight = maxHeight
        self.openStudio = openConnection
    }

    private var effectiveColumns: [MenuColumn] {
        entry.columns.isEmpty ? [MenuColumn(id: "col-1", blocks: [])] : entry.columns
    }

    private var paneWidth: CGFloat {
        let cols = effectiveColumns
        guard cols.count > 1 else { return CGFloat(cols.first?.width ?? 320) }
        switch entry.presentation {
        case .columns:
            let sum = cols.reduce(0.0) { $0 + max(240, $1.width) }
            let dividers = Double(cols.count - 1) * 33
            return CGFloat(sum + dividers)
        case .pages:
            let pageIndex = min(activePage, cols.count - 1)
            return CGFloat(max(280, cols[pageIndex].width))
        }
    }

    public var body: some View {
        let cols = effectiveColumns
        let footerReserve: CGFloat = 58
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let maxHeight {
                    let bodyLimit = max(160, maxHeight - footerReserve)
                    ScrollView(.vertical) {
                        scrollableBody(cols)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: bodyLimit)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    scrollableBody(cols)
                }
            }
            .hoverPopUpHost(content: content, defaultPanelID: entry.defaultHoverID)

            Divider().padding(.top, 14).padding(.bottom, 8).padding(.horizontal, 18)
            HStack {
                Button("Studio…", action: openSettings)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .buttonStyle(FooterButtonStyle())
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
        }
        .frame(width: paneWidth)
        .frame(maxHeight: maxHeight)
    }

    private func scrollableBody(_ cols: [MenuColumn]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                switch content.connection {
                case .notConfigured:
                    Text("Add a source in Studio (CLIProxy Hub, Antigravity CLI, Machine, or Cloud Credits).")
                        .foregroundStyle(.secondary)
                case .connecting where content.accounts.isEmpty:
                    ProgressView().frame(maxWidth: .infinity)
                case let .failed(message):
                    problem(Label(message, systemImage: "exclamationmark.triangle"))
                default:
                    EmptyView()
                }
                if let historyProblem = content.historyProblem {
                    problem(Label(historyProblem, systemImage: "clock.badge.exclamationmark"))
                        .font(.caption)
                }
            }

            if !content.accounts.isEmpty || !content.machines.isEmpty || !content.credits.isEmpty {
                if cols.count > 1, entry.presentation == .pages {
                    pagedBody(cols)
                } else if cols.count > 1 {
                    multiColumnBody(cols)
                } else if let first = cols.first {
                    BlockStack(blocks: first.blocks, content: content)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
    }

    private func multiColumnBody(_ cols: [MenuColumn]) -> some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(Array(cols.enumerated()), id: \.element.id) { index, column in
                if index > 0 {
                    Divider()
                }
                VStack(alignment: .leading, spacing: 10) {
                    if let title = column.title, !title.isEmpty {
                        Text(title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }
                    BlockStack(blocks: column.blocks, content: content)
                }
                .frame(width: max(220, CGFloat(column.width) - 36), alignment: .leading)
            }
        }
        // The dividers between columns stretch to any height they are offered. Without this the
        // row takes the whole height the popover offers, so it reports the wrong size and the
        // popover shows the middle of a taller layout, cut off at the top and the footer.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func pagedBody(_ cols: [MenuColumn]) -> some View {
        let clamped = min(max(activePage, 0), cols.count - 1)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.22)) { activePage = max(0, clamped - 1) }
                } label: {
                    Image(systemName: "chevron.left").font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .disabled(clamped == 0)
                .foregroundStyle(clamped == 0 ? .tertiary : .secondary)

                HStack(spacing: 4) {
                    ForEach(Array(cols.enumerated()), id: \.element.id) { index, column in
                        Button {
                            withAnimation(.snappy(duration: 0.22)) { activePage = index }
                        } label: {
                            Text(column.title?.isEmpty == false ? column.title! : "Page \(index + 1)")
                                .font(.caption.weight(index == clamped ? .semibold : .regular))
                                .foregroundStyle(index == clamped ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill(index == clamped ? Color.primary.opacity(0.10) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 4)
                Button {
                    withAnimation(.snappy(duration: 0.22)) { activePage = min(cols.count - 1, clamped + 1) }
                } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .disabled(clamped == cols.count - 1)
                .foregroundStyle(clamped == cols.count - 1 ? .tertiary : .secondary)
            }
            BlockStack(blocks: cols[clamped].blocks, content: content)
                .id(cols[clamped].id)
                .transition(.opacity)
        }
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    if value.translation.width < -30, clamped < cols.count - 1 {
                        withAnimation(.snappy(duration: 0.22)) { activePage = clamped + 1 }
                    } else if value.translation.width > 30, clamped > 0 {
                        withAnimation(.snappy(duration: 0.22)) { activePage = clamped - 1 }
                    }
                }
        )
    }

    /// A problem, as a button to the studio where the source can be inspected.
    @ViewBuilder
    private func problem(_ label: some View) -> some View {
        if openStudio != nil {
            Button(action: openSettings) {
                HStack(spacing: 4) {
                    label
                    Image(systemName: "chevron.right").imageScale(.small).opacity(0.7)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.tight)
            .help("Open Studio")
        } else {
            label.foregroundStyle(Palette.tight)
        }
    }

    private func openSettings() {
        if let openStudio {
            openStudio()
            return
        }
        dismiss()
        NSApplication.shared.activate()
        openWindow(id: Self.settingsWindow)
    }
}

/// The menu's own controls: quiet until the pointer is on one, then lit like a menu item, so they
/// read as buttons without competing with the numbers above.
private struct FooterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration)
    }

    private struct Label: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(hovering ? .primary : .secondary)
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
