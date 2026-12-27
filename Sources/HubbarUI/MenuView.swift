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
    /// Opens the studio window, at one box when a row or a problem is about it.
    let openStudio: ((StudioSelection?) -> Void)?
    /// Closes the menu, for Escape.
    let close: (() -> Void)?
    /// Reads every source now. Without it the menu offers no Refresh.
    let refresh: (() -> Void)?
    private let quit: () -> Void
    @State private var activePage = 0
    @State private var rows = MenuRows()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The id of the window that holds the unified studio canvas.
    public static let settingsWindow = "settings"

    public init(content: MenuContent, entry: MenuBarEntry? = nil, maxHeight: CGFloat? = nil, openStudio: ((StudioSelection?) -> Void)? = nil, close: (() -> Void)? = nil, refresh: (() -> Void)? = nil,
                quit: @escaping () -> Void = { NSApplication.shared.terminate(nil) }) {
        self.content = content
        self.entry = entry ?? content.layout.items.first ?? MenuBarEntry(id: "main", name: "Main")
        self.maxHeight = maxHeight
        self.openStudio = openStudio
        self.close = close
        self.refresh = refresh
        self.quit = quit
    }

    private var effectiveColumns: [MenuColumn] {
        entry.columns.isEmpty ? [MenuColumn(id: "col-1", blocks: [])] : entry.columns
    }

    private static let edge = Scale.block
    /// Between two columns: air, a hairline and air.
    private static let columnGap: CGFloat = 33

    private static func contentWidth(_ column: MenuColumn) -> CGFloat {
        max(240, CGFloat(column.width)) - 2 * edge
    }

    private var paneWidth: CGFloat {
        let cols = effectiveColumns
        guard cols.count > 1 else { return CGFloat(cols.first?.width ?? 320) }
        switch entry.presentation {
        case .columns:
            return cols.map(Self.contentWidth).reduce(0, +) + CGFloat(cols.count - 1) * Self.columnGap + 2 * Self.edge
        case .pages:
            let pageIndex = min(activePage, cols.count - 1)
            return CGFloat(max(280, cols[pageIndex].width))
        }
    }

    public var body: some View {
        let cols = effectiveColumns
        let _ = rows.openInStudio = openStudio
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let maxHeight {
                    ScrollViewReader { reader in
                        ScrollView(.vertical) {
                            scrollableBody(cols)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .onChange(of: rows.picked) { _, picked in
                            if let picked { reader.scrollTo(picked) }
                        }
                    }
                    .frame(maxHeight: max(160, maxHeight - MenuFooter.height))
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    scrollableBody(cols)
                }
            }
            .hoverPopUpHost(content: content, defaultPanelID: entry.defaultHoverID)

            MenuFooter(refreshing: content.refreshing, lastRead: content.clock(content.now), openStudio: { openSettings() }, refresh: refresh, quit: quit)
        }
        .frame(width: paneWidth)
        .environment(\.menuRows, rows)
        .background { ShortcutKeys(place: .menu, press: press) }
    }

    private func scrollableBody(_ cols: [MenuColumn]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(notices(cols)) { NoticeRow(notice: $0, open: opening($0)) }
            if hasNumbers, shows(cols.flatMap(\.blocks)) { blocks(cols) }
        }
        .padding(.horizontal, Self.edge)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A problem opens the source that has it, anything else the studio as it is.
    private func opening(_ notice: Notice) -> (() -> Void)? {
        guard openStudio != nil else { return nil }
        let trouble = notice.kind == .problem ? content.troubles.first : nil
        return { openSettings(at: trouble.map { .source($0.id) }) }
    }

    // MARK: Keys

    private func press(_ shortcut: Shortcut) {
        switch shortcut {
        case .menuUp: rows.go(.up)
        case .menuDown: rows.go(.down)
        case .menuPageLeft: goAside(.left, -1)
        case .menuPageRight: goAside(.right, 1)
        case .menuOpen: rows.openPicked()
        case .menuClose: if !rows.letGo() { close?() }
        case .menuStudio: openSettings()
        case .menuRefresh: if !content.refreshing { refresh?() }
        case .menuQuit: quit()
        default: break
        }
    }

    /// To the next page, or in a menu of columns to the next column.
    private func goAside(_ direction: StudioDirection, _ step: Int) {
        guard entry.presentation == .pages else { return _ = rows.go(direction) }
        let page = min(max(activePage + step, 0), effectiveColumns.count - 1)
        guard page != activePage else { return }
        rows.letGo()
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { activePage = page }
    }

    @ViewBuilder
    private func blocks(_ cols: [MenuColumn]) -> some View {
        if cols.count > 1, entry.presentation == .pages {
            pagedBody(cols)
        } else if cols.count > 1 {
            multiColumnBody(cols)
        } else if let first = cols.first {
            BlockStack(blocks: first.blocks, content: content)
        }
    }

    private var hasNumbers: Bool { !content.accounts.isEmpty || !content.machines.isEmpty || !content.credits.isEmpty }
    private func shows(_ blocks: [Block]) -> Bool { blocks.contains { BlockView.shows($0, content) } }

    /// What is going on where the numbers are missing or old, each in one short line.
    func notices(_ cols: [MenuColumn]? = nil) -> [Notice] {
        let blocks = (cols ?? effectiveColumns).flatMap(\.blocks)
        var notices: [Notice] = []
        switch content.connection {
        case .notConfigured where !hasNumbers: return [Notice(kind: .empty, text: "No sources yet. Add one in Studio.")]
        case .connecting where !hasNumbers: notices.append(Notice(kind: .waiting, text: "Reading your sources…"))
        case let .failed(message): notices.append(Notice(kind: .problem, text: message))
        case .live where !hasNumbers: notices.append(Notice(kind: .empty, text: "Your sources sent no numbers yet. Check them in Studio."))
        default: break
        }
        if let problem = content.historyProblem { notices.append(Notice(kind: .history, text: problem)) }
        if hasNumbers, !shows(blocks) {
            notices.append(Notice(kind: .empty, text: blocks.isEmpty ? "This menu is empty. Add blocks in Studio." : "Nothing in this menu has numbers yet. Check its sources in Studio."))
        }
        return notices
    }

    private func multiColumnBody(_ cols: [MenuColumn]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cols.enumerated()), id: \.element.id) { index, column in
                if index > 0 {
                    Divider().frame(width: Self.columnGap)
                }
                VStack(alignment: .leading, spacing: 12) {
                    if let title = column.title, !title.isEmpty {
                        CutText(title).font(Scale.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    }
                    BlockStack(blocks: column.blocks, content: content)
                }
                .frame(width: Self.contentWidth(column), alignment: .leading)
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
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { activePage = max(0, clamped - 1) }
                } label: {
                    Image(systemName: "chevron.left").font(Scale.small.weight(.semibold)).accessibilityLabel("Previous page")
                }
                .buttonStyle(.bare)
                .help("Previous page", .menuPageLeft)
                .disabled(clamped == 0)
                .foregroundStyle(clamped == 0 ? Palette.track : Palette.caption)

                HStack(spacing: 4) {
                    ForEach(Array(cols.enumerated()), id: \.element.id) { index, column in
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { activePage = index }
                        } label: {
                            Text(column.title?.isEmpty == false ? column.title! : "Page \(index + 1)")
                                .font(Scale.small.weight(index == clamped ? .semibold : .regular))
                                .foregroundStyle(index == clamped ? Color.primary : Palette.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill(index == clamped ? Color.primary.opacity(0.10) : Color.clear)
                                )
                        }
                        .buttonStyle(.bare)
                        .accessibilityAddTraits(index == clamped ? .isSelected : [])
                    }
                }
                Spacer(minLength: 4)
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { activePage = min(cols.count - 1, clamped + 1) }
                } label: {
                    Image(systemName: "chevron.right").font(Scale.small.weight(.semibold)).accessibilityLabel("Next page")
                }
                .buttonStyle(.bare)
                .help("Next page", .menuPageRight)
                .disabled(clamped == cols.count - 1)
                .foregroundStyle(clamped == cols.count - 1 ? Palette.track : Palette.caption)
            }
            BlockStack(blocks: cols[clamped].blocks, content: content)
                .id(cols[clamped].id)
                .transition(.opacity)
        }
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    if value.translation.width < -30, clamped < cols.count - 1 {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { activePage = clamped + 1 }
                    } else if value.translation.width > 30, clamped > 0 {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { activePage = clamped - 1 }
                    }
                }
        )
    }

    private func openSettings(at box: StudioSelection? = nil) {
        if let openStudio {
            openStudio(box)
            return
        }
        dismiss()
        NSApplication.shared.activate()
        openWindow(id: Self.settingsWindow)
    }
}

/// One line about numbers that are missing or old.
struct Notice: Identifiable, Equatable {
    enum Kind { case waiting, empty, problem, history }

    let kind: Kind
    let text: String
    var id: String { text }

    var symbol: String {
        switch kind {
        case .waiting, .empty: "tray"
        case .problem: "exclamationmark.triangle.fill"
        case .history: "clock.badge.exclamationmark"
        }
    }
}

/// A notice, as a button to the studio where the source can be looked at.
private struct NoticeRow: View {
    let notice: Notice
    let open: (() -> Void)?

    var body: some View {
        if let open, notice.kind != .waiting {
            Button(action: open) { row(opens: true) }.buttonStyle(QuietButtonStyle()).padding(.horizontal, -8).help("Open the studio")
                .menuRow("notice:\(notice.id)", open: open)
        } else {
            row(opens: false)
        }
    }

    private func row(opens: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Scale.gap) {
            if notice.kind == .waiting {
                ProgressView().controlSize(.small).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            } else {
                Image(systemName: notice.symbol).foregroundStyle(isProblem ? Palette.tight : Palette.caption)
            }
            Text(notice.text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if opens {
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Palette.caption).accessibilityHidden(true)
            }
        }
        .font(Scale.body)
        .foregroundStyle(notice.kind == .waiting ? Palette.caption : Color.primary)
    }

    private var isProblem: Bool { notice.kind == .problem || notice.kind == .history }
}

/// The controls under every menu, each with its shortcut.
struct MenuFooter: View {
    /// What it takes under what the menu shows.
    static let height: CGFloat = 44

    var refreshing = false
    var lastRead: String?
    let openStudio: () -> Void
    /// Opens the program behind the menu, where one is.
    var lookInto: (() -> Void)?
    let refresh: (() -> Void)?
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
            Button(action: openStudio) { label("Studio", hints ? Shortcut.menuStudio.mark : nil) }
                .help("Change what hubbar shows", .menuStudio)
            if let lookInto { Button(action: lookInto) { label("Look Into", nil) }.help("See why this menu shows what it does") }
            if let refresh {
                Button(action: refresh) { label("Refresh", hints ? Shortcut.menuRefresh.mark : nil, busy: refreshing) }
                    .disabled(refreshing)
                    .help("Read every source now.\(lastRead.map { " Last read \($0)." } ?? "")", .menuRefresh)
            }
            Spacer(minLength: Scale.gap)
            Button(action: quit) { label("Quit", hints ? Shortcut.menuQuit.mark : nil) }
                .help("Quit hubbar", .menuQuit)
        }
    }

    private func label(_ title: String, _ hint: String?, busy: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(title)
            if busy {
                ProgressView().controlSize(.mini)
            } else if let hint {
                Text(hint).font(Scale.small).foregroundStyle(Palette.caption).accessibilityHidden(true)
            }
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
