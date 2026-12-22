import HubbarCore
import SwiftUI

/// The one Add menu: every kind of thing the studio makes, each with a line on what it is for.
/// Source asks which kind next, and a menu bar item what it is about, in the same panel.
struct StudioAddMenu: View {
    let add: (StudioAddKind) -> Void
    let addSource: (StudioSourceChoice) -> Void
    var addItem: (StudioItemChoice) -> Void = { _ in }
    /// What else a right click on the canvas offers, under the things to add.
    var onCanvas: [StudioAction] = []
    let close: () -> Void

    enum Page { case everything, sources, menuBarItems }

    @State var page = Page.everything

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if page != .everything {
                    IconButton("chevron.left", "Back to everything you can add") { turn(to: .everything) }
                }
                Text(page.title)
                    .font(Scale.compact)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton("xmark", "Close", .close, action: close)
            }
            .padding(.leading, page == .everything ? 8 : 2)
            .padding([.trailing, .top], 2)
            .padding(.bottom, 4)

            switch page {
            case .sources:
                ForEach(StudioSourceChoice.allCases) { choice in
                    StudioMenuRow(title: choice.title, summary: choice.summary, symbol: choice.symbol) { addSource(choice) }
                }
            case .menuBarItems:
                ForEach(StudioItemChoice.allCases) { choice in
                    StudioMenuRow(title: choice.title, summary: choice.summary, symbol: choice.symbol) { addItem(choice) }
                }
            case .everything:
                ForEach(StudioAddKind.allCases) { kind in
                    StudioMenuRow(title: kind.title, summary: kind.summary, symbol: kind.symbol, more: kind == .source || kind == .menuBarItem) {
                        switch kind {
                        case .source: turn(to: .sources)
                        case .menuBarItem: turn(to: .menuBarItems)
                        default: add(kind)
                        }
                    }
                }
                if !onCanvas.isEmpty {
                    Divider().padding(.vertical, 4)
                    ForEach(onCanvas, id: \.title) { action in
                        StudioMenuRow(title: action.title, summary: "", symbol: action.symbol, shortcut: action.shortcut, dense: true) {
                            close()
                            action.run()
                        }
                        .disabled(!action.enabled)
                    }
                }
            }
        }
        .environment(\.rowsAcross, 1)
        .padding(8)
        .frame(width: StudioAddSpot.menuSize.width)
        .findable("add-menu")
        .studioPanel()
        .background { WindowReader(window: $window) }
    }

    @State private var window: NSWindow?

    /// Shows the kinds of one thing, or everything again. The keyboard goes along to the new rows.
    private func turn(to page: Page) {
        self.page = page
        if KeyboardReach.shared.visible { KeyboardReach.enter(page.firstRow, in: window) }
    }
}

extension StudioAddMenu.Page {
    var title: String {
        switch self {
        case .everything: "Add"
        case .sources: "Add a source"
        case .menuBarItems: "Add a menu bar item"
        }
    }

    /// Where the keyboard goes: past the buttons in the header, one to close and one to go back.
    var firstRow: KeyboardReach.Place { .controlAfter(self == .everything ? 1 : 2) }
}

/// Tells a view which window it is in.
struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context _: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context _: Context) { view.found = { window = $0 } }

    final class Reader: NSView {
        var found: (NSWindow?) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = window
            Task { @MainActor [weak self] in self?.found(window) }
        }
    }
}

extension EnvironmentValues {
    /// How many controls stand side by side where the arrows go from one to the next. Zero where
    /// they do not.
    @Entry var rowsAcross = 0
}

/// A row of the Add menu or of Find: an icon, a title, and what it is. The Add menu explains each
/// under its title; Find, which is scanned by name, says it in a word at the end of the line.
struct StudioMenuRow: View {
    let title: String
    let summary: String
    let symbol: String
    var shortcut: Shortcut?
    var more = false
    /// Whether it is one line high.
    var dense = false
    var highlighted = false
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let shape = Corner.shape(Corner.control)
        Button(action: action) {
            HStack(spacing: 10) {
                Tile(face: .symbol(symbol), size: dense ? 22 : 30)
                if dense {
                    CutText(title).font(Scale.body.weight(.medium))
                    Spacer(minLength: 12)
                    Text(summary).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1).layoutPriority(-1)
                    if let shortcut { KeyCap(shortcut.mark) }
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(Scale.body.weight(.medium))
                        Text(summary).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                if more {
                    Image(systemName: "chevron.right").font(Scale.small.weight(.semibold)).foregroundStyle(Palette.caption)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(highlighted ? Color.accentColor.opacity(0.2) : hovered ? Color.primary.opacity(0.06) : Color.clear, in: shape)
            .overlay { if highlighted { shape.strokeBorder(Color.accentColor.opacity(0.6)) } }
            .contentShape(shape)
        }
        .buttonStyle(.bare)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityIdentifier("row:\(title)")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        .onHover { hovered = $0 }
    }
}

/// Find or do anything: type to find a box, a view or an action, then Return runs the one
/// highlighted. Up and Down move the highlight; Escape closes.
struct StudioCommandPalette: View {
    var prompt = "Find or do anything"
    let commands: [StudioCommand]
    let close: () -> Void

    @State var query = ""
    @State private var highlighted = 0

    /// Worked out when asked, so Return runs what fits the words typed by then, drawn or not.
    private var found: [StudioCommand] { Array(StudioCommand.matching(query, in: commands).prefix(40)) }

    var body: some View {
        let found = found
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(Scale.compact).foregroundStyle(Palette.caption)
                KeyboardField(prompt: prompt, text: typing, font: .preferredFont(forTextStyle: .title3)) { step in
                    highlighted = min(max(highlighted + step, 0), max(0, self.found.count - 1))
                } ended: { ending in
                    switch ending {
                    case .submitted: run()
                    case .cancelled: close()
                    case .left: break
                    }
                }
            }
            .padding(12)
            Divider()
            if found.isEmpty {
                Text(query.isEmpty ? "Nothing to link yet. Add another box first." : "Nothing fits \"\(query)\"")
                    .font(Scale.body)
                    .foregroundStyle(Palette.caption)
                    .padding(16)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(found.enumerated()), id: \.element.id) { index, command in
                                if index == 0 || found[index - 1].group != command.group {
                                    Text(command.group.rawValue)
                                        .font(Scale.small.weight(.medium))
                                        .foregroundStyle(Palette.caption)
                                        .padding(.horizontal, 8)
                                        .padding(.top, index == 0 ? 2 : 10)
                                        .padding(.bottom, 2)
                                }
                                StudioMenuRow(title: command.title, summary: command.detail, symbol: command.symbol, shortcut: command.shortcut, dense: true, highlighted: index == highlighted) {
                                    close()
                                    command.run()
                                }
                                .id(command.id)
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 380)
                    .onChange(of: highlighted) { _, index in
                        if found.indices.contains(index) { reader.scrollTo(found[index].id) }
                    }
                }
            }
        }
        .frame(width: 520)
        .findable("find")
        .fixedSize(horizontal: false, vertical: true)
        .studioPanel()
    }

    private var typing: Binding<String> {
        Binding { query } set: {
            query = $0
            highlighted = 0
        }
    }

    private func run() {
        let found = found
        guard found.indices.contains(highlighted) else { return }
        let command = found[highlighted]
        close()
        command.run()
    }
}

/// The menu bar as it looks right now, item by item, across the top of the studio. A click on an
/// item opens it on the canvas.
struct StudioLiveMenuBar: View {
    let items: [MenuBarEntry]
    let content: MenuContent
    let selectedItemID: String?
    var alerts: [StudioAlert] = []
    var openAlert: (StudioAlert) -> Void = { _ in }
    var troubles: [SourceTrouble] = []
    var openTrouble: (SourceTrouble) -> Void = { _ in }
    /// What a right click on an item offers.
    var menu: (String) -> [[StudioAction]] = { _ in [] }
    let open: (String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("Your menu bar").font(Scale.body).foregroundStyle(Palette.caption).fixedSize()
            ViewThatFits(in: .horizontal) {
                strip
                ScrollView(.horizontal) { strip }.scrollIndicators(.never)
            }
            Spacer(minLength: 0)
            StudioProblemLine(troubles: troubles, open: openTrouble)
            StudioAlertLine(alerts: alerts, open: openAlert)
        }
        .padding(.horizontal, 16)
        .frame(height: InfiniteCanvasStudio.liveBarHeight)
        .background(Ground.raised)
        .overlay(alignment: .bottom) { Rectangle().fill(Ground.edge).frame(height: 1) }
    }

    private var strip: some View {
        HStack(spacing: 2) {
            if items.isEmpty {
                Text("Nothing here yet").font(MenuBarItem.font).padding(.horizontal, 8).padding(.vertical, 3)
            }
            ForEach(items) { item in
                Button { open(item.id) } label: { itemLabel(item) }
                    .buttonStyle(LiveItemStyle(selected: selectedItemID == item.id))
                    .help("Edit \(item.name)")
                    .contextMenu { ActionButtons(groups: menu(item.id)) }
                    .accessibilityIdentifier("live:\(item.id)")
            }
        }
        .fixedSize()
        .padding(3)
        .background(Color(white: 0.09), in: Corner.shape(8))
        .outline(Corner.shape(8).strokeBorder(Color.white.opacity(0.14)))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func itemLabel(_ item: MenuBarEntry) -> some View {
        if MenuBarStrip.shows(blocks: item.menuBar, content: content) {
            MenuBarStrip(blocks: item.menuBar, content: content)
        } else {
            Text(item.name).font(MenuBarItem.font)
        }
    }
}

/// The same actions as a right click menu of SwiftUI's, for what does not lie on the canvas.
private struct ActionButtons: View {
    let groups: [[StudioAction]]

    var body: some View {
        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
            if index > 0 { Divider() }
            ForEach(group, id: \.title) { action in
                Button(role: action.mark == .danger ? .destructive : nil, action: action.run) {
                    Label(action.title, systemImage: action.symbol)
                }
                .keyboardShortcut(action.shortcut?.chords[0].swiftUI)
                .disabled(!action.enabled)
            }
        }
    }
}

private struct LiveItemStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View { Face(selected: selected, configuration: configuration) }

    private struct Face: View {
        let selected: Bool
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(selected ? 0.24 : hovering ? 0.12 : 0), in: Corner.shape(6))
                .contentShape(Corner.shape(6))
                .onHover { hovering = $0 }
        }
    }
}
