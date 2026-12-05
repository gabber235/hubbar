import HubbarCore
import SwiftUI

/// The contextual right-side inspector for `InfiniteCanvasStudio`.
/// Shows inline settings for whichever Source, Pool, Menu Bar Item, Hover Panel, or Block is
/// selected, or the Block Palette when nothing is selected.
struct StudioInspector: View {
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: StudioSelection?
    @Binding var activeTarget: SurfaceTarget?
    let content: MenuContent
    let actions: StudioActions

    var body: some View {
        switch selection {
        case let .block(id):
            if let located = layout.locateAnywhere(id), let block = layout.block(id) {
                let count = layout[located.target].count
                VStack(spacing: 0) {
                    if count > 1 {
                        HStack(spacing: 8) {
                            Text("Order").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                layout.move(id, to: located.target, at: max(0, located.index - 1))
                            } label: {
                                Label("Up", systemImage: "arrow.up").labelStyle(.iconOnly)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(located.index == 0)
                            .help("Move block earlier")

                            Button {
                                layout.move(id, to: located.target, at: min(count, located.index + 2))
                            } label: {
                                Label("Down", systemImage: "arrow.down").labelStyle(.iconOnly)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(located.index >= count - 1)
                            .help("Move block later")
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        Divider()
                    }
                    BlockInspector(
                        block: block,
                        surface: located.target.surface,
                        content: content,
                        layout: $layout,
                        selection: Binding(
                            get: { if case let .block(b) = selection { b } else { nil } },
                            set: { selection = $0.map(StudioSelection.block) }
                        ),
                        rename: actions.renamePool
                    )
                }
            } else {
                paletteView
            }

        case let .source(id):
            if let source = content.sources.first(where: { $0.id == id }) {
                SourceInspectorView(source: source, health: content.sourceHealth[id] ?? .idle, actions: actions) {
                    selection = nil
                }
                .id(id)
            } else {
                paletteView
            }

        case let .pool(id):
            if let pool = content.pools.first(where: { $0.id == id }) {
                PoolInspectorView(pool: pool, content: content, actions: actions) {
                    selection = nil
                }
                .id(id)
            } else {
                paletteView
            }

        case let .menuItem(id):
            if let index = layout.items.firstIndex(where: { $0.id == id }) {
                MenuItemInspectorView(
                    entry: $layout.items[index],
                    hoverPanels: layout.hoverPanels,
                    canDelete: layout.items.count > 1,
                    onDelete: {
                        layout.removeMenuBarItem(id)
                        selection = nil
                    }
                )
            } else {
                paletteView
            }

        case let .hoverPanel(id):
            if let index = layout.hoverPanels.firstIndex(where: { $0.id == id }) {
                HoverPanelInspectorView(
                    panel: $layout.hoverPanels[index],
                    onDelete: {
                        layout.removeHoverPanel(id)
                        selection = nil
                    }
                )
            } else {
                paletteView
            }

        case nil:
            paletteView
        }
    }

    private var defaultInsertTarget: SurfaceTarget {
        if let activeTarget, layout.targetExists(activeTarget) { return activeTarget }
        if let firstItem = layout.items.first, let firstCol = firstItem.columns.first {
            return .column(itemID: firstItem.id, columnID: firstCol.id)
        }
        return .menuBar(itemID: layout.items.first?.id ?? "main")
    }

    private var paletteView: some View {
        let target = defaultInsertTarget
        let kinds = target.surface.studioKinds
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Studio Palette").font(.headline)
                    Text("Click any node on the canvas to configure it inline, or click a block below to insert it into the selected surface.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Image(systemName: "target").foregroundStyle(Color.accentColor)
                    Text("Inserting into: \(targetLabel(target))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(kinds, id: \.self) { kind in
                        let info = BlockInfo.of(kind)
                        Button {
                            if let newID = layout.insert(kind, into: target, at: layout[target].count) {
                                selection = .block(newID)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: info.symbol).foregroundStyle(Palette.used)
                                    Text(info.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                                Text(info.summary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !layout.canvas.wires.isEmpty {
                    Divider().padding(.vertical, 4)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Custom Wires").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(layout.canvas.wires) { wire in
                            HStack(spacing: 6) {
                                Text("\(wire.fromNode) → \(wire.toNode)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    layout.removeWire(wire.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove wire")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
            .padding(16)
        }
        .scrollIndicators(.never)
    }

    private func targetLabel(_ target: SurfaceTarget) -> String {
        switch target {
        case let .menuBar(itemID):
            let name = layout.items.first(where: { $0.id == itemID })?.name ?? itemID
            return "\(name) · Menu Bar"
        case let .column(itemID, columnID):
            let item = layout.items.first(where: { $0.id == itemID })
            let col = item?.columns.first(where: { $0.id == columnID })
            return "\(item?.name ?? itemID) · \(col?.title ?? "Menu")"
        case let .hover(panelID):
            let name = layout.hoverPanels.first(where: { $0.id == panelID })?.name ?? panelID
            return "Hover · \(name)"
        }
    }
}

// MARK: Source Inline Inspector

private struct SourceInspectorView: View {
    let source: SourceConfig
    let health: SourceHealth
    let actions: StudioActions
    let onDeleted: () -> Void

    @State private var name: String = ""
    @State private var enabled: Bool = true
    @State private var url: String = ""
    @State private var keeperURL: String = ""
    @State private var cliPath: String = ""
    @State private var pollSeconds: String = ""
    @State private var providerName: String = ""
    @State private var secretPrimary: String = ""
    @State private var secretSecondary: String = ""
    @State private var topUpDollars: String = ""
    @State private var topUpNote: String = ""
    @State private var error: String?
    @State private var savedBanner = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.displayName).font(.title3.weight(.semibold))
                        Text(source.kind.rawValue).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Enabled", isOn: $enabled).labelsHidden().toggleStyle(.switch)
                }

                if case let .failed(msg) = health {
                    Label(msg, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Palette.out)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.out.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Configuration").font(.subheadline.weight(.semibold))
                    TextField("Display name", text: $name)
                        .textFieldStyle(.roundedBorder)

                    switch source.kind {
                    case .cliProxy:
                        TextField("Hub URL (https://...)", text: $url).textFieldStyle(.roundedBorder)
                        SecureField("Management key (Keychain)", text: $secretPrimary).textFieldStyle(.roundedBorder)
                        TextField("Usage Keeper URL (optional)", text: $keeperURL).textFieldStyle(.roundedBorder)
                        SecureField("Usage Keeper password (Keychain)", text: $secretSecondary).textFieldStyle(.roundedBorder)

                    case .antigravity:
                        TextField("agy CLI path (auto-detected if empty)", text: $cliPath).textFieldStyle(.roundedBorder)
                        TextField("Poll interval seconds (default 120)", text: $pollSeconds).textFieldStyle(.roundedBorder)
                        if let found = AntigravityCLI.discoverExecutable(configuredPath: cliPath) {
                            Label("Detected: \(found)", systemImage: "checkmark.circle.fill")
                                .font(.caption).foregroundStyle(Palette.used)
                        } else {
                            Label("agy binary not found on PATH", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(Palette.tight)
                        }

                    case .machine:
                        TextField("Agent URL (http://host:9410)", text: $url).textFieldStyle(.roundedBorder)
                        SecureField("Bearer token (Keychain)", text: $secretPrimary).textFieldStyle(.roundedBorder)
                        TextField("Poll interval seconds (default 10)", text: $pollSeconds).textFieldStyle(.roundedBorder)

                    case .cloudCredits:
                        Picker("Provider", selection: $providerName) {
                            Text("Anthropic").tag("anthropic")
                            Text("OpenAI").tag("openai")
                            Text("Google").tag("google")
                            Text("OpenCode").tag("opencode")
                            Text("OpenRouter").tag("openrouter")
                            Text("Claude").tag("claude")
                        }
                        TextField("API Base URL (optional)", text: $url).textFieldStyle(.roundedBorder)
                        SecureField("Admin / API key (Keychain)", text: $secretPrimary).textFieldStyle(.roundedBorder)
                        Divider()
                        Text("Credit Top-Up Ledger").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            TextField("Amount ($)", text: $topUpDollars).textFieldStyle(.roundedBorder)
                            TextField("Note", text: $topUpNote).textFieldStyle(.roundedBorder)
                            Button("Add") {
                                guard let amount = Double(topUpDollars.trimmingCharacters(in: .whitespaces)), amount != 0 else {
                                    error = "Enter a non-zero dollar amount."
                                    return
                                }
                                if let problem = actions.addCreditTopUp?(source.id, amount, topUpNote.isEmpty ? nil : topUpNote) {
                                    error = problem
                                } else {
                                    error = nil
                                    topUpDollars = ""
                                    topUpNote = ""
                                }
                            }
                        }

                    default:
                        TextField("Endpoint URL", text: $url).textFieldStyle(.roundedBorder)
                        SecureField("Token", text: $secretPrimary).textFieldStyle(.roundedBorder)
                    }
                }

                if let error {
                    Text(error).font(.caption).foregroundStyle(Palette.out)
                }
                if savedBanner {
                    Label("Saved & reconnecting…", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(Palette.used)
                }

                HStack {
                    Button("Save Source") { save() }
                        .buttonStyle(.borderedProminent)
                    if let syncNow = actions.syncNow {
                        Button("Sync Now", action: syncNow)
                    }
                }

                Divider()

                Button(role: .destructive) {
                    actions.deleteSource?(source.id)
                    onDeleted()
                } label: {
                    Label("Remove Source", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(Palette.out)
                        .background(Palette.out.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            .padding(18)
        }
        .onAppear { load() }
    }

    private func load() {
        name = source.name ?? ""
        enabled = source.enabled
        url = source.options["url"] ?? ""
        keeperURL = source.options["usageKeeperURL"] ?? ""
        cliPath = source.options["cliPath"] ?? ""
        pollSeconds = source.options["pollSeconds"] ?? ""
        providerName = source.options["provider"] ?? "openrouter"
    }

    private func save() {
        var updated = source
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.enabled = enabled

        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKeeper = keeperURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCLI = cliPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPoll = pollSeconds.trimmingCharacters(in: .whitespacesAndNewlines)

        if source.kind == .cliProxy || source.kind == .machine {
            guard Self.isValidHTTPURL(cleanURL) else {
                error = "Enter a valid http:// or https:// URL."
                savedBanner = false
                return
            }
        } else if !cleanURL.isEmpty, !Self.isValidHTTPURL(cleanURL) {
            error = "API base URL must be a valid http:// or https:// URL."
            savedBanner = false
            return
        }
        if !cleanKeeper.isEmpty, !Self.isValidHTTPURL(cleanKeeper) {
            error = "Usage Keeper URL must be a valid http:// or https:// URL."
            savedBanner = false
            return
        }
        if !cleanPoll.isEmpty {
            guard let seconds = Double(cleanPoll), seconds >= 1 else {
                error = "Poll interval must be at least 1 second."
                savedBanner = false
                return
            }
        }

        var opts = updated.options
        if !cleanURL.isEmpty { opts["url"] = cleanURL } else { opts.removeValue(forKey: "url") }
        if !cleanKeeper.isEmpty { opts["usageKeeperURL"] = cleanKeeper } else { opts.removeValue(forKey: "usageKeeperURL") }
        if !cleanCLI.isEmpty { opts["cliPath"] = cleanCLI } else { opts.removeValue(forKey: "cliPath") }
        if !cleanPoll.isEmpty { opts["pollSeconds"] = cleanPoll } else { opts.removeValue(forKey: "pollSeconds") }
        if source.kind == .cloudCredits { opts["provider"] = providerName }
        updated.options = opts

        var secrets: [String: String] = [:]
        if !secretPrimary.isEmpty {
            secrets[source.kind == .cliProxy ? "management-key" : "token"] = secretPrimary
        }
        if !secretSecondary.isEmpty {
            secrets["usage-keeper-password"] = secretSecondary
        }

        if let problem = actions.upsertSource?(updated, secrets) {
            error = problem
            savedBanner = false
        } else {
            error = nil
            secretPrimary = ""
            secretSecondary = ""
            savedBanner = true
        }
    }

    private static func isValidHTTPURL(_ text: String) -> Bool {
        guard let parsed = URL(string: text),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = parsed.host(), !host.isEmpty else {
            return false
        }
        return true
    }
}

// MARK: Pool Inspector

private struct PoolInspectorView: View {
    let pool: Pool
    let content: MenuContent
    let actions: StudioActions
    let onDeleted: () -> Void

    @State private var name = ""
    @State private var short = ""
    @State private var overflow = ""
    @State private var selectedAccounts: Set<String> = []
    @State private var localLogs = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Pool").font(.title3.weight(.semibold))
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                TextField("Short name (menu bar)", text: $short).textFieldStyle(.roundedBorder)

                Picker("Overflow into", selection: $overflow) {
                    Text("None").tag("")
                    ForEach(content.pools.filter { $0.id != pool.id }) { other in
                        Text(other.name).tag(other.id)
                    }
                }

                Toggle("Include local Claude Code / Codex logs", isOn: $localLogs)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Member Accounts").font(.subheadline.weight(.semibold))
                    ForEach(content.accounts) { account in
                        Toggle(account.label, isOn: Binding(
                            get: { selectedAccounts.contains(account.id.rawValue) },
                            set: { on in
                                if on { selectedAccounts.insert(account.id.rawValue) }
                                else { selectedAccounts.remove(account.id.rawValue) }
                            }
                        ))
                    }
                }

                Button("Save Pool") {
                    let configPool = Config.Pool(
                        id: pool.id,
                        name: name.isEmpty ? pool.name : name,
                        short: short.isEmpty ? nil : short,
                        accounts: Array(selectedAccounts).sorted(),
                        overflow: overflow.isEmpty ? nil : overflow,
                        localLogs: localLogs
                    )
                    _ = actions.upsertPool?(configPool)
                }
                .buttonStyle(.borderedProminent)

                Divider()
                Button(role: .destructive) {
                    actions.deletePool?(pool.id)
                    onDeleted()
                } label: {
                    Label("Remove Pool", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(Palette.out)
                        .background(Palette.out.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            .padding(18)
        }
        .onAppear {
            name = pool.name
            short = pool.short
            overflow = pool.overflow ?? ""
            selectedAccounts = Set(pool.accounts.map(\.rawValue))
            localLogs = pool.localLogs
        }
    }
}

// MARK: Menu Bar Item Inspector

private struct MenuItemInspectorView: View {
    @Binding var entry: MenuBarEntry
    let hoverPanels: [HoverPanelLayout]
    let canDelete: Bool
    let onDelete: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Menu Bar Item").font(.title3.weight(.semibold))
                TextField("Item Name", text: $entry.name).textFieldStyle(.roundedBorder)

                Picker("Multi-Column Mode", selection: $entry.presentation) {
                    Text("Side-by-Side Columns").tag(MenuBarEntry.Presentation.columns)
                    Text("Swipeable Pages").tag(MenuBarEntry.Presentation.pages)
                }
                .pickerStyle(.segmented)

                Picker("Default Hover Panel", selection: Binding(
                    get: { entry.defaultHoverID ?? "" },
                    set: { entry.defaultHoverID = $0.isEmpty ? nil : $0 }
                )) {
                    Text("Automatic").tag("")
                    ForEach(hoverPanels) { panel in
                        Text(panel.name).tag(panel.id)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(entry.presentation == .columns ? "Columns" : "Pages").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("Add") {
                            let idx = entry.columns.count + 1
                            entry.columns.append(MenuColumn(title: entry.presentation == .columns ? "Column \(idx)" : "Page \(idx)"))
                        }
                        .controlSize(.small)
                    }
                    ForEach($entry.columns) { $col in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                TextField("Title", text: Binding(
                                    get: { col.title ?? "" },
                                    set: { col.title = $0.isEmpty ? nil : $0 }
                                ))
                                .textFieldStyle(.roundedBorder)
                                if entry.columns.count > 1 {
                                    Button(role: .destructive) {
                                        entry.columns.removeAll { $0.id == col.id }
                                    } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Palette.out)
                                }
                            }
                            HStack {
                                Text("Width: \(Int(col.width))pt").font(.caption).foregroundStyle(.secondary)
                                Slider(value: $col.width, in: 240 ... 480, step: 20)
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                }

                if canDelete {
                    Divider()
                    Button(role: .destructive, action: onDelete) {
                        Label("Remove Menu Bar Item", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundStyle(Palette.out)
                            .background(Palette.out.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
        }
    }
}

// MARK: Hover Panel Inspector

private struct HoverPanelInspectorView: View {
    @Binding var panel: HoverPanelLayout
    let onDelete: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Hover Submenu Panel").font(.title3.weight(.semibold))
                TextField("Panel Name", text: $panel.name).textFieldStyle(.roundedBorder)

                Picker("Trigger", selection: $panel.trigger) {
                    Text("Pool Row").tag(HoverPanelLayout.Trigger.pool)
                    Text("Machine Row").tag(HoverPanelLayout.Trigger.machine)
                    Text("Cloud Credits Row").tag(HoverPanelLayout.Trigger.creditAccount)
                    Text("Custom Block").tag(HoverPanelLayout.Trigger.custom)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Width: \(Int(panel.width))pt").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $panel.width, in: 240 ... 460, step: 20)
                }

                Divider()
                Button(role: .destructive, action: onDelete) {
                    Label("Remove Hover Panel", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(Palette.out)
                        .background(Palette.out.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            .padding(18)
        }
    }
}
