import HubbarCore
import SwiftUI

/// The one Add menu: every kind of thing the studio makes, each with a line on what it is for.
/// Source asks which kind next, and a menu bar item what it is about, in the same panel.
struct StudioAddMenu: View {
    let add: (StudioAddKind) -> Void
    let addSource: (StudioSourceChoice) -> Void
    var addItem: (StudioItemChoice) -> Void = { _ in }
    let close: () -> Void

    @State var choosingSource = false
    @State var choosingItem = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                if choosingSource || choosingItem {
                    Button {
                        (choosingSource, choosingItem) = (false, false)
                    } label: {
                        Label(choosingSource ? "Add a source" : "Add a menu bar item", systemImage: "chevron.left")
                    }
                    .buttonStyle(.plain)
                    .font(.headline)
                    .help("Back to everything you can add")
                } else {
                    Text("Add to the studio").font(.headline)
                }
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close (Escape)")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)

            if choosingSource {
                ForEach(StudioSourceChoice.allCases) { choice in
                    StudioMenuRow(title: choice.title, summary: choice.summary, symbol: choice.symbol) { addSource(choice) }
                }
            } else if choosingItem {
                ForEach(StudioItemChoice.allCases) { choice in
                    StudioMenuRow(title: choice.title, summary: choice.summary, symbol: choice.symbol) { addItem(choice) }
                }
            } else {
                ForEach(StudioAddKind.allCases) { kind in
                    StudioMenuRow(title: kind.title, summary: kind.summary, symbol: kind.symbol, more: kind == .source || kind == .menuBarItem) {
                        switch kind {
                        case .source: choosingSource = true
                        case .menuBarItem: choosingItem = true
                        default: add(kind)
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(width: StudioAddSpot.menuSize.width)
        .findable("add-menu")
        .studioPanel()
    }
}

/// A row of the Add menu or the command palette: an icon, a title and a line under it.
struct StudioMenuRow: View {
    let title: String
    let summary: String
    let symbol: String
    var more = false
    var highlighted = false
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .frame(width: 22)
                    .foregroundStyle(highlighted ? Color.white : Palette.used)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout.weight(.medium))
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(highlighted ? Color.white.opacity(0.85) : Color.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if more {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(highlighted ? Color.white : Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                highlighted ? Color.accentColor : hovered ? Color.primary.opacity(0.06) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("row:\(title)")
        .onHover { hovered = $0 }
    }
}

/// Find or do anything: type to find a box, a view or an action, then Return runs the one
/// highlighted. Up and Down move the highlight; Escape closes.
struct StudioCommandPalette: View {
    let commands: [StudioCommand]
    let close: () -> Void

    @State var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    var body: some View {
        let found = Array(StudioCommand.matching(query, in: commands).prefix(40))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find or do anything", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .accessibilityIdentifier("find-field")
                    .onSubmit { run(found) }
                    .onKeyPress(.downArrow) {
                        highlighted = min(highlighted + 1, max(0, found.count - 1))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        highlighted = max(highlighted - 1, 0)
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        close()
                        return .handled
                    }
                Text("esc")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.2)))
            }
            .padding(12)
            Divider()
            if found.isEmpty {
                Text("Nothing fits \"\(query)\"")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(16)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(found.enumerated()), id: \.element.id) { index, command in
                                if index == 0 || found[index - 1].group != command.group {
                                    Text(command.group.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.top, index == 0 ? 2 : 8)
                                }
                                StudioMenuRow(title: command.title, summary: command.detail, symbol: command.symbol, highlighted: index == highlighted) {
                                    close()
                                    command.run()
                                }
                                .id(command.id)
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 340)
                    .onChange(of: highlighted) { _, index in
                        if found.indices.contains(index) { reader.scrollTo(found[index].id) }
                    }
                }
            }
            Divider()
            Text("↑↓ to move   ↩ to run   esc to close")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
        }
        .frame(width: 520)
        .findable("find")
        .fixedSize(horizontal: false, vertical: true)
        .studioPanel()
        // Not as it appears: the field is not in the window yet then, and an open editor's name field
        // gets the keyboard instead.
        .task { focused = true }
        .onChange(of: query) { highlighted = 0 }
    }

    private func run(_ found: [StudioCommand]) {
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
    let open: (String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("Your menu bar, live")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 2) {
                if items.isEmpty {
                    Text("Nothing here yet")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                }
                ForEach(items) { item in
                    Button {
                        open(item.id)
                    } label: {
                        itemLabel(item)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                selectedItemID == item.id ? Color.white.opacity(0.22) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Open \(item.name) on the canvas")
                    .accessibilityIdentifier("live:\(item.id)")
                }
            }
            .padding(3)
            .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .environment(\.colorScheme, .dark)
            if !items.isEmpty {
                Text("Click an item to edit it")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            StudioProblemLine(troubles: troubles, open: openTrouble)
            StudioAlertLine(alerts: alerts, open: openAlert)
        }
        .padding(.horizontal, 16)
        .frame(height: InfiniteCanvasStudio.liveBarHeight)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private func itemLabel(_ item: MenuBarEntry) -> some View {
        let shown = item.menuBar.filter { BlockView.shows($0, content, on: .menuBar) }
        if shown.isEmpty {
            Text(item.name).font(.system(size: 13, weight: .medium))
        } else {
            HStack(spacing: 8) {
                ForEach(shown) { block in
                    MenuBarItem(block: block, content: content)
                }
            }
            .font(.system(size: 13, weight: .medium))
            .monospacedDigit()
        }
    }
}

extension View {
    /// The look of a panel floating over the studio canvas.
    func studioPanel() -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
            .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
    }
}
