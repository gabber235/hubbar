import HubbarCore
import SwiftUI

/// The editor of whatever is selected on the studio canvas: a source, a lone account's pool, a
/// menu bar item, a hover panel, a block or a wire. It opens in place, beside what it edits;
/// budgets, areas and notes edit on their own cards, so they open nothing here.
struct StudioInspector: View {
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: StudioSelection?
    @Binding var activeTarget: SurfaceTarget?
    let content: MenuContent
    /// The budgets as the studio edits them, to tell a lone account from a budget.
    let budgets: [Config.Budget]
    /// Saves an edit of the budgets as an undo step of its own.
    let editBudgets: (([Config.Budget]) -> [Config.Budget]) -> Void
    let actions: StudioActions
    let links: [StudioLink]
    let unlink: (StudioLink) -> Void
    /// Removes a source; false when it stayed.
    let removeSource: (String) -> Bool

    var body: some View {
        switch selection {
        case let .block(id):
            if let located = layout.locateAnywhere(id), let block = layout.block(id) {
                let count = layout[located.target].count
                let destinations = compatibleTargets(for: block)
                VStack(spacing: 0) {
                    if count > 1 || destinations.count > 1 {
                        HStack(spacing: 6) {
                            if destinations.count > 1 {
                                Choices("Where it is", selection: Binding(
                                    get: { located.target },
                                    set: { dest in
                                        guard dest != located.target else { return }
                                        layout.move(id, to: dest, at: layout[dest].count)
                                        activeTarget = dest
                                    }
                                ), destinations.map { ($0, targetLabel($0)) })
                            } else {
                                Text(targetLabel(located.target)).font(Scale.body).foregroundStyle(Palette.caption).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            if count > 1 {
                                HStack(spacing: 0) {
                                    IconButton("arrow.up", "Move block earlier", size: 26) {
                                        layout.move(id, to: located.target, at: max(0, located.index - 1))
                                    }
                                    .disabled(located.index == 0)
                                    IconButton("arrow.down", "Move block later", size: 26) {
                                        layout.move(id, to: located.target, at: min(count, located.index + 2))
                                    }
                                    .disabled(located.index >= count - 1)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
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
                        rename: actions.renamePool,
                        reorderPools: actions.reorderPools,
                        reorderAccounts: actions.reorderAccounts
                    )
                }
            } else {
                EmptyView()
            }

        case let .source(id):
            if let source = content.sources.first(where: { $0.id == id }) {
                SourceInspectorView(source: source, health: content.sourceHealth[id] ?? .idle, actions: actions) {
                    if removeSource(id) { selection = nil }
                }
                .id(id)
            } else {
                EmptyView()
            }

        case let .pool(id):
            // A budget opens in place on its card; only an account in no budget opens a panel
            // here, to make it a budget.
            if budgets.budget(id) == nil, let pool = content.pools.first(where: { $0.id == id }) {
                PoolInspectorView(pool: pool) { editBudgets { $0.creatingBudget(for: pool) } }
                .id(id)
            } else {
                EmptyView()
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
                EmptyView()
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
                EmptyView()
            }

        case let .link(id):
            if let link = links.first(where: { $0.id == id }) {
                LinkInspectorView(link: link, name: name(of:), unlink: { unlink(link) })
            } else {
                EmptyView()
            }

        case .area, .note, nil:
            EmptyView()
        }
    }

    /// The name a person gave a node, for sentences about links.
    private func name(of node: StudioNode) -> String {
        switch node {
        case let .source(id): content.sources.first { $0.id == id }?.displayName ?? id
        case let .pool(id): content.pools.first { $0.id == id }?.name ?? id
        case let .item(id): layout.items.first { $0.id == id }?.name ?? id
        case let .hover(id): layout.hoverPanels.first { $0.id == id }?.name ?? id
        }
    }

    private func compatibleTargets(for block: Block) -> [SurfaceTarget] {
        let targets = layout.items.flatMap { item in
            [.menuBar(itemID: item.id)] + item.columns.map { SurfaceTarget.column(itemID: item.id, columnID: $0.id) }
        } + layout.hoverPanels.map { .hover(panelID: $0.id) }
        return targets.filter { layout.takes(block, at: $0) }
    }

    private func targetLabel(_ target: SurfaceTarget) -> String {
        switch target {
        case let .menuBar(itemID):
            return "\(layout.items.first { $0.id == itemID }?.name ?? itemID), in the menu bar"
        case let .column(itemID, columnID):
            guard let item = layout.items.first(where: { $0.id == itemID }) else { return itemID }
            guard item.columns.count > 1, let index = item.columns.firstIndex(where: { $0.id == columnID }) else { return "\(item.name), in the menu" }
            return "\(item.name), \(item.columns[index].shownTitle(at: index))"
        case let .hover(panelID):
            return layout.hoverPanels.first { $0.id == panelID }?.name ?? panelID
        }
    }
}

// MARK: Link Inspector

/// Says what a selected wire means in plain words, and removes it.
private struct LinkInspectorView: View {
    let link: StudioLink
    let name: (StudioNode) -> String
    let unlink: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(meaning).font(Scale.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            if let locked = link.locked {
                Label { Text(locked).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "lock.fill") }
                    .font(Scale.body)
                    .foregroundStyle(Palette.caption)
            } else {
                Button(action: unlink) { Label("Unlink", systemImage: "scissors") }
                    .buttonStyle(.studio(.danger, fills: true))
                    .help("Take this wire away (Delete)")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var meaning: String {
        let from = name(link.from)
        let to = name(link.to)
        return switch link.kind {
        case .members: "\(to) uses the accounts of \(from)."
        case .credits: "When \(to) runs out, \(from) pays."
        case .overflow: "When \(from) runs out, \(to) takes over."
        case .shows: "\(to) shows \(from)."
        case .hover: "Pointing at a row in \(from) opens \(to)."
        }
    }
}

// MARK: Source Inline Inspector

private struct SourceInspectorView: View {
    let source: SourceConfig
    let health: SourceHealth
    let actions: StudioActions
    let remove: () -> Void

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
    @State private var alertCPU: String = ""
    @State private var alertMemory: String = ""
    @State private var alertDisk: String = ""
    @State private var topUpNote: String = ""
    @State private var error: String?
    @State private var savedBanner = false
    /// The last test's answer, and whether a test is running.
    @State private var check: SourceCheck?
    @State private var testing = false

    private static let defaultProviderNames: Set<String> = [
        "Anthropic", "OpenAI", "Google", "OpenCode", "OpenRouter", "Claude", "",
    ]

    var body: some View {
        EditorPane(.symbol(source.kind.symbol), source.displayName, kind: source.kind.word, remove: ("Remove source", remove)) {
            if case let .failed(message) = health, enabled { problem(message) }

            Field("Name", $name, prompt: source.displayName)
            settings
        } trailing: {
            Toggle("On", isOn: $enabled).labelsHidden().toggleStyle(.switch).controlSize(.small).help(enabled ? "On" : "Off")
        } footer: {
            if let error { problem(error) }

            HStack(spacing: 8) {
                Button("Save") { save() }.buttonStyle(.studio(.primary)).accessibilityLabel("Save source")
                if let testSource = actions.testSource {
                    Button(testing ? "Testing" : "Test connection") { test(testSource) }
                        .buttonStyle(.studio())
                        .disabled(testing)
                        .help("Try these settings once, without saving them")
                }
                if let syncNow = actions.syncNow {
                    Button("Sync now", action: syncNow).buttonStyle(.studio(.quiet))
                }
            }
            if savedBanner {
                Label("Saved", systemImage: "checkmark.circle.fill").font(Scale.body).foregroundStyle(Palette.used)
            }
            if let check { SourceCheckLabel(check: check) }
        }
        .onAppear { load() }
    }

    private func problem(_ message: String) -> some View {
        Label { Text(message).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .font(Scale.body)
            .foregroundStyle(Palette.out)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.out.opacity(0.10), in: Corner.shape(8))
    }

    /// What this kind of source needs, each field named.
    @ViewBuilder
    private var settings: some View {
        switch source.kind {
        case .cliProxy:
            Field("Address", $url, prompt: "https://hub.example.net")
            Field("Management key", $secretPrimary, prompt: Self.kept, secret: true)
            Field("Usage Keeper address", $keeperURL, prompt: "Optional", note: "Keeps the history the forecast learns from.")
            if !keeperURL.isEmpty {
                Field("Usage Keeper password", $secretSecondary, prompt: Self.kept, secret: true)
            }

        case .antigravity:
            let found = AntigravityCLI.discoverExecutable(configuredPath: cliPath)
            Field("Where agy is", $cliPath, prompt: found ?? "/usr/local/bin/agy")
            if found == nil {
                Label("agy is not on this Mac", systemImage: "exclamationmark.triangle.fill").font(Scale.body).foregroundStyle(Palette.tightText)
            }
            Field("Look every", $pollSeconds, prompt: "120", unit: "seconds")

        case .machine:
            Field("Address", $url, prompt: "http://host:9410")
            Field("Token", $secretPrimary, prompt: Self.kept, secret: true)
            Field("Look every", $pollSeconds, prompt: "10", unit: "seconds")
            VStack(alignment: .leading, spacing: 6) {
                Text("Tell me above").font(Scale.body.weight(.semibold))
                HStack(spacing: 8) {
                    Field("CPU", $alertCPU, prompt: "Off", unit: "%")
                    Field("Memory", $alertMemory, prompt: "Off", unit: "%")
                    Field("Disk", $alertDisk, prompt: "Off", unit: "%")
                }
                Note("CPU and memory count after 10 minutes.")
            }

        case .cloudCredits:
            Setting("Provider") {
                Choices("Provider", selection: $providerName, [
                    ("anthropic", "Anthropic"), ("openai", "OpenAI"), ("google", "Google"),
                    ("opencode", "OpenCode"), ("openrouter", "OpenRouter"), ("claude", "Claude"),
                ])
                .onChange(of: providerName) { _, next in
                    if Self.defaultProviderNames.contains(name.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        name = CreditProvider(rawValue: next).displayName
                    }
                }
            }
            Field(creditKeyTitle, $secretPrimary, prompt: providerName == "anthropic" ? "sk-ant-admin..." : Self.kept, secret: true, note: creditProviderGuidance)
            Field("Address", $url, prompt: "Only for your own server")
            VStack(alignment: .leading, spacing: 6) {
                Text("Add money you paid in").font(Scale.body.weight(.semibold))
                HStack(alignment: .bottom, spacing: 8) {
                    Field("Dollars", $topUpDollars, prompt: "50").frame(width: 80)
                    Field("Note", $topUpNote, prompt: "Optional")
                    Button("Add", action: topUp).buttonStyle(.studio())
                }
            }

        default:
            Field("Address", $url, prompt: "https://")
            Field("Token", $secretPrimary, prompt: Self.kept, secret: true)
        }
    }

    private static let kept = "Kept in the Keychain"

    private func topUp() {
        guard let amount = Double(topUpDollars.trimmingCharacters(in: .whitespaces)), amount != 0 else {
            error = "Enter an amount in dollars."
            return
        }
        error = actions.addCreditTopUp?(source.id, amount, topUpNote.isEmpty ? nil : topUpNote)
        if error == nil { (topUpDollars, topUpNote) = ("", "") }
    }

    private var creditKeyTitle: String {
        ["anthropic", "openai"].contains(providerName) ? "Admin API key" : "API key"
    }

    private var creditProviderGuidance: String? {
        switch providerName {
        case "anthropic": "Make one in Console, Organization, Admin Keys. Other keys are refused."
        case "openai": "It needs the api.usage.read scope."
        default: nil
        }
    }

    private func load() {
        name = source.name ?? ""
        enabled = source.enabled
        url = source.options["url"] ?? ""
        keeperURL = source.options["usageKeeperURL"] ?? ""
        cliPath = source.options["cliPath"] ?? ""
        pollSeconds = source.options["pollSeconds"] ?? ""
        providerName = source.options["provider"] ?? "openrouter"
        alertCPU = source.options["alertCPU"] ?? ""
        alertMemory = source.options["alertMemory"] ?? ""
        alertDisk = source.options["alertDisk"] ?? ""
    }

    /// The source and secrets as the editor holds them, or nil with the reason shown.
    private func draft() -> (source: SourceConfig, secrets: [String: String])? {
        var updated = source
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.enabled = enabled

        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKeeper = keeperURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCLI = cliPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPoll = pollSeconds.trimmingCharacters(in: .whitespacesAndNewlines)

        if source.kind == .cliProxy || source.kind == .machine {
            guard Self.isValidHTTPURL(cleanURL) else {
                error = "The address starts with http:// or https://."
                savedBanner = false
                return nil
            }
        } else if !cleanURL.isEmpty, !Self.isValidHTTPURL(cleanURL) {
            error = "The address starts with http:// or https://."
            savedBanner = false
            return nil
        }
        if !cleanKeeper.isEmpty, !Self.isValidHTTPURL(cleanKeeper) {
            error = "The Usage Keeper address starts with http:// or https://."
            savedBanner = false
            return nil
        }
        if !cleanPoll.isEmpty {
            guard let seconds = Double(cleanPoll), seconds >= 1 else {
                error = "Look every 1 second or more."
                savedBanner = false
                return nil
            }
        }
        if source.kind == .cloudCredits, providerName == "anthropic", !secretPrimary.isEmpty,
           let keyProblem = CreditClient.anthropicKeyProblem(secretPrimary) {
            error = keyProblem
            savedBanner = false
            return nil
        }

        let cleanCPU = alertCPU.trimmingCharacters(in: .whitespaces)
        let cleanMemory = alertMemory.trimmingCharacters(in: .whitespaces)
        let cleanDisk = alertDisk.trimmingCharacters(in: .whitespaces)
        for value in [cleanCPU, cleanMemory, cleanDisk] where !value.isEmpty {
            guard let percent = Double(value), percent > 0, percent <= 100 else {
                error = "An alert is a percent from 1 to 100, or empty for off."
                savedBanner = false
                return nil
            }
        }

        var opts = updated.options
        if source.kind == .machine {
            if !cleanCPU.isEmpty { opts["alertCPU"] = cleanCPU } else { opts.removeValue(forKey: "alertCPU") }
            if !cleanMemory.isEmpty { opts["alertMemory"] = cleanMemory } else { opts.removeValue(forKey: "alertMemory") }
            if !cleanDisk.isEmpty { opts["alertDisk"] = cleanDisk } else { opts.removeValue(forKey: "alertDisk") }
        }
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
        return (updated, secrets)
    }

    private func test(_ testSource: @escaping @MainActor @Sendable (SourceConfig, [String: String]) async -> SourceCheck) {
        guard let (updated, secrets) = draft() else { return }
        error = nil
        check = nil
        testing = true
        Task {
            check = await testSource(updated, secrets)
            testing = false
        }
    }

    private func save() {
        guard let (updated, secrets) = draft() else { return }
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

/// A lone account's pool: hubbar made it because the account is in no budget. Its one action is to
/// make a budget of that account, which keeps the pool's id and so opens in place on its card,
/// where it is named and gets steps like any other budget.
private struct PoolInspectorView: View {
    let pool: Pool
    let createBudget: () -> Void

    var body: some View {
        EditorPane(.letters(pool.short), pool.name, kind: "Account") {
            Text("Make it a budget to name it, add a next step and get alerts.")
                .font(Scale.body)
                .foregroundStyle(Palette.caption)
                .fixedSize(horizontal: false, vertical: true)
            Button("Create budget", action: createBudget).buttonStyle(.studio(.primary, fills: true))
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
        EditorPane(.symbol("menubar.rectangle"), entry.name, kind: "Menu bar item", remove: canDelete ? ("Remove menu bar item", onDelete) : nil) {
            Field("Name", $entry.name, prompt: "Name")
            if !hoverPanels.isEmpty {
                Setting("Pointing at a row opens") {
                    Choices("Pointing at a row opens", selection: $entry.defaultHoverID, [(nil, "The panel for that row")] + hoverPanels.map { ($0.id, $0.name) })
                }
            }
            if entry.columns.count > 1 || entry.presentation == .pages {
                Setting("Show columns") {
                    Segments("Show columns", selection: $entry.presentation, [(.columns, "Side by side"), (.pages, "One at a time")])
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.presentation == .columns ? "Columns" : "Pages").font(Scale.body.weight(.semibold))
                ForEach(Array(entry.columns.enumerated()), id: \.element.id) { index, column in
                    self.column(index, column)
                }
                Button {
                    entry.columns.append(MenuColumn())
                } label: {
                    Label(entry.presentation == .columns ? "Add column" : "Add page", systemImage: "plus")
                }
                .buttonStyle(.studio())
            }
        }
    }

    private func column(_ index: Int, _ column: MenuColumn) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                TextField("Title", text: Binding(
                    get: { entry.columns[safeIndex: index]?.title ?? "" },
                    set: {
                        guard entry.columns.indices.contains(index) else { return }
                        entry.columns[index].title = $0.isEmpty ? nil : $0
                    }
                ), prompt: Text(column.shownTitle(at: index)))
                .labelsHidden()
                .fieldFace()
                if entry.columns.count > 1 {
                    HStack(spacing: 0) {
                        IconButton("chevron.up", "Move column earlier") { entry.columns.swapAt(index, index - 1) }.disabled(index == 0)
                        IconButton("chevron.down", "Move column later") { entry.columns.swapAt(index, index + 1) }.disabled(index >= entry.columns.count - 1)
                        IconButton("xmark", "Remove column") { entry.columns.removeAll { $0.id == column.id } }
                    }
                }
            }
            WidthSlider(width: Binding(
                get: { entry.columns[safeIndex: index]?.width ?? 320 },
                set: {
                    guard entry.columns.indices.contains(index) else { return }
                    entry.columns[index].width = $0
                }
            ), range: 240 ... 480)
        }
        .padding(8)
        .background(Ground.tint, in: Corner.shape(Corner.group))
    }
}

// MARK: Hover Panel Inspector

private struct HoverPanelInspectorView: View {
    @Binding var panel: HoverPanelLayout
    let onDelete: () -> Void

    var body: some View {
        EditorPane(.symbol("rectangle.on.rectangle"), panel.name, kind: "Hover panel", remove: ("Remove hover panel", onDelete)) {
            Field("Name", $panel.name, prompt: "Name")
            Setting("Opens over") {
                Choices("Opens over", selection: Binding(get: { panel.trigger }, set: { panel.open(over: $0) }), [
                    (.pool, "A budget"), (.machine, "A machine"), (.creditAccount, "Credits"), (.custom, "Only where you pick it"),
                ])
            }
            Setting("Width") { WidthSlider(width: $panel.width, range: 240 ... 460) }
        }
    }
}

private extension Array {
    subscript(safeIndex index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// How the editor's one-off try of a source went: green when it answered, red with the reason when not.
struct SourceCheckLabel: View {
    let check: SourceCheck

    var body: some View {
        Label(check.words, systemImage: check.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
            .font(Scale.body)
            .foregroundStyle(check.ok ? Palette.used : Palette.out)
            .fixedSize(horizontal: false, vertical: true)
    }
}
