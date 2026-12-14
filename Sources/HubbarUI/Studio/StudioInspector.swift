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
    /// The budgets as the studio edits them, for the pool panel to save into.
    let budgets: [Config.Budget]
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
                let destinations = compatibleTargets(for: block.kind)
                VStack(spacing: 0) {
                    if count > 1 || destinations.count > 1 {
                        HStack(spacing: 8) {
                            if destinations.count > 1 {
                                Menu {
                                    ForEach(destinations, id: \.self) { dest in
                                        Button {
                                            layout.move(id, to: dest, at: layout[dest].count)
                                            activeTarget = dest
                                        } label: {
                                            if dest == located.target {
                                                Label(targetLabel(dest), systemImage: "checkmark")
                                            } else {
                                                Text(targetLabel(dest))
                                            }
                                        }
                                    }
                                } label: {
                                    Label(targetLabel(located.target), systemImage: "arrow.left.arrow.right")
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                }
                                .menuStyle(.borderlessButton)
                                .help("Move block to another column, menu bar, or hover panel")
                            } else {
                                Text("Order").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if count > 1 {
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
            // A budget opens in place on its card; only a lone account's pool edits here.
            if budgets.budget(id) == nil, let pool = content.pools.first(where: { $0.id == id }) {
                PoolInspectorView(pool: pool, content: content, budgets: budgets, actions: actions)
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

    private func compatibleTargets(for kind: Block.Kind) -> [SurfaceTarget] {
        var targets: [SurfaceTarget] = []
        for item in layout.items {
            if Surface.menuBar.studioKinds.contains(kind) {
                targets.append(.menuBar(itemID: item.id))
            }
            if Surface.menu.studioKinds.contains(kind) {
                for col in item.columns {
                    targets.append(.column(itemID: item.id, columnID: col.id))
                }
            }
        }
        if Surface.hover.studioKinds.contains(kind) {
            for panel in layout.hoverPanels {
                targets.append(.hover(panelID: panel.id))
            }
        }
        return targets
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

// MARK: Link Inspector

/// Says what a selected wire means in plain words, and removes it.
private struct LinkInspectorView: View {
    let link: StudioLink
    let name: (StudioNode) -> String
    let unlink: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Link").font(.title3.weight(.semibold))
            Text(meaning)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if let locked = link.locked {
                Label(locked, systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button(role: .destructive, action: unlink) {
                    Label("Unlink", systemImage: "scissors")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                Text("Or press Delete. Undo with Command Z.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
    }

    private var meaning: String {
        let from = name(link.from)
        let to = name(link.to)
        return switch link.kind {
        case .members: "The accounts of \(from) count toward the budget \(to)."
        case .overflow: "When \(from) runs out, \(to) takes over."
        case .shows: "The menu bar item \(to) shows \(from)."
        case .hover: "Hovering a row in \(from) opens the panel \(to)."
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
                        .fixedSize(horizontal: false, vertical: true)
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
                        Divider()
                        Text("Alerts").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            TextField("CPU above (%)", text: $alertCPU).textFieldStyle(.roundedBorder)
                            TextField("Memory above (%)", text: $alertMemory).textFieldStyle(.roundedBorder)
                            TextField("Disk above (%)", text: $alertDisk).textFieldStyle(.roundedBorder)
                        }
                        Text("Tells you once when CPU or memory stays above this for 10 minutes, or a disk fills past it. Leave empty for no alert.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                    case .cloudCredits:
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Provider").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Picker("Provider", selection: $providerName) {
                                Text("Anthropic").tag("anthropic")
                                Text("OpenAI").tag("openai")
                                Text("Google").tag("google")
                                Text("OpenCode").tag("opencode")
                                Text("OpenRouter").tag("openrouter")
                                Text("Claude").tag("claude")
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onChange(of: providerName) { _, next in
                                if Self.defaultProviderNames.contains(name.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                    name = CreditProvider(rawValue: next).displayName
                                }
                            }
                        }
                        TextField("API Base URL (optional)", text: $url).textFieldStyle(.roundedBorder)
                        SecureField(creditKeyPlaceholder, text: $secretPrimary).textFieldStyle(.roundedBorder)
                        if let guidance = creditProviderGuidance {
                            Text(guidance)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Divider()
                        Text("Credit Top-Up Ledger").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                TextField("Amount ($)", text: $topUpDollars).textFieldStyle(.roundedBorder)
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
                            TextField("Note (optional)", text: $topUpNote).textFieldStyle(.roundedBorder)
                        }

                    default:
                        TextField("Endpoint URL", text: $url).textFieldStyle(.roundedBorder)
                        SecureField("Token", text: $secretPrimary).textFieldStyle(.roundedBorder)
                    }
                }

                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Palette.out)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if savedBanner {
                    Label("Saved & reconnecting…", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(Palette.used)
                }

                HStack {
                    Button("Save Source") { save() }
                        .buttonStyle(.borderedProminent)
                    if let testSource = actions.testSource {
                        Button {
                            test(testSource)
                        } label: {
                            if testing {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("Testing")
                                }
                            } else {
                                Text("Test connection")
                            }
                        }
                        .disabled(testing)
                        .help("Try these settings once, without saving them")
                    }
                    if let syncNow = actions.syncNow {
                        Button("Sync Now", action: syncNow)
                    }
                }
                if let check {
                    SourceCheckLabel(check: check)
                }

                Divider()

                Button(role: .destructive) {
                    remove()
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

    private var creditKeyPlaceholder: String {
        switch providerName {
        case "anthropic": "Admin API key (sk-ant-admin...)"
        case "openai": "Organization Admin API key (Keychain)"
        case "openrouter": "OpenRouter API key (Keychain)"
        default: "API key (Keychain)"
        }
    }

    private var creditProviderGuidance: String? {
        switch providerName {
        case "anthropic":
            "Anthropic Cost Reports require an Admin API key (sk-ant-admin...) from Console > Organization > Admin Keys. Standard sk-ant-api keys are rejected. Add purchased credit amounts in the top-up ledger to track remaining balance."
        case "openai":
            "OpenAI Organization Costs requires an Admin key with api.usage.read scope. Add purchased credits in the top-up ledger to forecast runway."
        default:
            nil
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
                error = "Enter a valid http:// or https:// URL."
                savedBanner = false
                return nil
            }
        } else if !cleanURL.isEmpty, !Self.isValidHTTPURL(cleanURL) {
            error = "API base URL must be a valid http:// or https:// URL."
            savedBanner = false
            return nil
        }
        if !cleanKeeper.isEmpty, !Self.isValidHTTPURL(cleanKeeper) {
            error = "Usage Keeper URL must be a valid http:// or https:// URL."
            savedBanner = false
            return nil
        }
        if !cleanPoll.isEmpty {
            guard let seconds = Double(cleanPoll), seconds >= 1 else {
                error = "Poll interval must be at least 1 second."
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
                error = "An alert is a percent from 1 to 100, or empty for none."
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

/// A lone account's pool: hubbar made it because the account is in no budget. Naming it saves it
/// as a budget of that one account, which then opens in place on its card.
private struct PoolInspectorView: View {
    let pool: Pool
    let content: MenuContent
    let budgets: [Config.Budget]
    let actions: StudioActions

    /// Why the last save did not happen.
    @State private var problem: String?
    @State private var name = ""
    @State private var short = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Pool").font(.title3.weight(.semibold))
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                TextField("Short name (menu bar)", text: $short).textFieldStyle(.roundedBorder)
                Text("Naming this account's pool makes it a budget you can add steps to.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Save Pool") { problem = save() }
                    .buttonStyle(.borderedProminent)
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(Palette.out)
                }

                if let reorderPools = actions.reorderPools, content.pools.count > 1 {
                    Divider()
                    OrderListSection(
                        title: "Pool order",
                        entries: content.pools.map { ReorderEntry(id: $0.id, title: $0.name, detail: $0.short) },
                        onReorder: reorderPools,
                        onReset: { reorderPools([]) }
                    )
                }
            }
            .padding(18)
        }
        .onAppear {
            name = pool.name
            short = pool.short
        }
    }

    /// Saves the names as a budget of this one account. Returns why it could not, or nil.
    private func save() -> String? {
        let saved = Config.Budget.saving(pool, name: name.isEmpty ? pool.name : name, short: short.isEmpty ? nil : String(short.prefix(3)), in: budgets)
        return actions.replaceBudgets?(saved)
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

                VStack(alignment: .leading, spacing: 6) {
                    Text("Name").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TextField("Item Name", text: $entry.name).textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Multi-Column Mode").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Picker("Multi-Column Mode", selection: $entry.presentation) {
                        Text("Side-by-Side").tag(MenuBarEntry.Presentation.columns)
                        Text("Swipeable Pages").tag(MenuBarEntry.Presentation.pages)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: .infinity)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Default Hover Panel").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Picker("Default Hover Panel", selection: Binding(
                        get: { entry.defaultHoverID ?? "" },
                        set: { entry.defaultHoverID = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("Automatic").tag("")
                        ForEach(hoverPanels) { panel in
                            Text(panel.name).tag(panel.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                    ForEach(Array(entry.columns.enumerated()), id: \.element.id) { idx, col in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                TextField("Title", text: Binding(
                                    get: { entry.columns[safeIndex: idx]?.title ?? "" },
                                    set: {
                                        guard entry.columns.indices.contains(idx) else { return }
                                        entry.columns[idx].title = $0.isEmpty ? nil : $0
                                    }
                                ))
                                .textFieldStyle(.roundedBorder)

                                if entry.columns.count > 1 {
                                    Button {
                                        entry.columns.swapAt(idx, idx - 1)
                                    } label: {
                                        Image(systemName: "chevron.up")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(idx == 0)
                                    .help("Move column earlier")

                                    Button {
                                        entry.columns.swapAt(idx, idx + 1)
                                    } label: {
                                        Image(systemName: "chevron.down")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(idx >= entry.columns.count - 1)
                                    .help("Move column later")

                                    Button(role: .destructive) {
                                        entry.columns.removeAll { $0.id == col.id }
                                    } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Palette.out)
                                    .help("Remove column")
                                }
                            }
                            HStack {
                                Text("Width: \(Int(col.width))pt")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                    .frame(width: 82, alignment: .leading)
                                Slider(
                                    value: Binding(
                                        get: { entry.columns[safeIndex: idx]?.width ?? 320 },
                                        set: {
                                            guard entry.columns.indices.contains(idx) else { return }
                                            entry.columns[idx].width = $0
                                        }
                                    ),
                                    in: 240 ... 480,
                                    step: 20
                                )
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

                VStack(alignment: .leading, spacing: 6) {
                    Text("Name").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TextField("Panel Name", text: $panel.name).textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Trigger").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Picker("Trigger", selection: $panel.trigger) {
                        Text("Pool Row").tag(HoverPanelLayout.Trigger.pool)
                        Text("Machine Row").tag(HoverPanelLayout.Trigger.machine)
                        Text("Cloud Credits Row").tag(HoverPanelLayout.Trigger.creditAccount)
                        Text("Custom Block").tag(HoverPanelLayout.Trigger.custom)
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Width: \(Int(panel.width))pt").font(.caption).foregroundStyle(.secondary).monospacedDigit()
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
            .font(.caption)
            .foregroundStyle(check.ok ? Palette.used : Palette.out)
            .fixedSize(horizontal: false, vertical: true)
    }
}
