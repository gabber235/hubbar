import HubbarCore
import SwiftUI

/// One metric, declared once: what it is called, whom it can be about, which shapes its data has,
/// and how to read it. The looks it offers, its settings, its place in a list and in the menu bar
/// all follow from this, so a new metric is one more of these in its topic's list.
@MainActor
struct MetricInfo {
    /// Where a list row puts it.
    enum RowPlace {
        /// It is the row's own name.
        case name
        /// A mark before the name.
        case lead
        /// A capsule after the name.
        case badge
        /// Text and graph at the end of the row.
        case end
    }

    let metric: Metric
    let topic: Block.Topic
    let title: String
    let summary: String
    let symbol: String
    let shapes: [DataShape]
    /// The look a block starts with, in the menu, in a wide block, and in the menu bar.
    let look: Look
    let wideLook: Look
    let barLook: Look
    let place: RowPlace
    /// What a list row calls it, where its number alone would not say.
    let rowTitle: String?
    /// The words for counting up and down, and which one it starts with.
    let counts: (up: String, down: String)?
    let countsDown: Bool
    /// The limit it starts with in the menu bar, for a metric that is about limits. A menu has the
    /// room, so there it starts with all of them.
    let window: WindowSelection?
    /// Whether it shows one week of days or two.
    let choosesDays: Bool
    /// Whether the menu shows its number; rows of a table say it all themselves.
    let showsNumber: Bool
    /// Switches of its own.
    let switches: [BlockSetting]
    /// Switches it has only in a list row.
    let rowSwitches: [BlockSetting]
    private let read: (any BlockEntity, Ask) -> [Reading]

    /// What a block asks a metric for, from its settings.
    struct Ask {
        let content: MenuContent
        var down = false
        var window = WindowSelection.primary
        var days = 7
        /// Whether names are short.
        var short = false
        /// Whether the reset goes along with the name.
        var reset = false
        /// Whether it is one of several in a list row.
        var inRow = false
        /// Whether that row gives each limit a line of its own, so the rest need not repeat them.
        var besideLimits = false
        /// Whether those lines go account by account.
        var byAccount = false
    }

    init<Entity: BlockEntity>(
        _ metric: Metric, _ title: String, _ summary: String, symbol: String, shapes: [DataShape] = [],
        look: Look = .none, wide: Look? = nil, bar: Look? = nil, place: RowPlace = .end, rowTitle: String? = nil,
        counts: (up: String, down: String)? = nil, countsDown: Bool = false, window: WindowSelection? = nil,
        choosesDays: Bool = false, showsNumber: Bool = true, switches: [BlockSetting] = [], rowSwitches: [BlockSetting] = [],
        read: @escaping (Entity, Ask) -> [Reading]
    ) {
        self.metric = metric
        topic = Entity.topic
        self.title = title
        self.summary = summary
        self.symbol = symbol
        self.shapes = shapes
        self.look = look
        wideLook = wide ?? look
        barLook = bar ?? look
        self.place = place
        self.rowTitle = rowTitle
        self.counts = counts
        self.countsDown = countsDown
        self.window = window
        self.choosesDays = choosesDays
        self.showsNumber = showsNumber
        self.switches = switches
        self.rowSwitches = rowSwitches
        self.read = { entity, ask in (entity as? Entity).map { read($0, ask) } ?? [] }
    }

    func readings(of entity: any BlockEntity, _ ask: Ask) -> [Reading] { read(entity, ask) }

    /// Every metric hubbar has, by topic in the order the palette offers them.
    static let all = budget + machine + credit + account

    static func of(_ metric: Metric, about topic: Block.Topic?) -> MetricInfo? {
        all.first { $0.metric == metric && $0.topic == topic }
    }

    /// The looks it can take on `surface`, with their names there.
    func looks(on surface: Surface) -> [BlockSetting.Choice] {
        var looks: [BlockSetting.Choice] = []
        for shape in shapes {
            for look in shape.looks where !looks.contains(where: { $0.value == look.rawValue }) && (surface != .menuBar || look.fitsMenuBar) {
                looks.append(.init(value: look.rawValue, label: shape.title(look)))
            }
        }
        return looks + (surface == .menuBar ? [Look.icon] : []).map { .init(value: $0.rawValue, label: $0.title) } + [.init(value: Look.none.rawValue, label: Look.none.title)]
    }

    /// A subject's name: the same metric for every topic.
    static func name<Entity: BlockEntity>(_ entity: Entity.Type, _ summary: String, switches: [BlockSetting] = []) -> MetricInfo {
        MetricInfo(.name, "Name", summary, symbol: "textformat", place: .name, switches: switches) { (entity: Entity, ask) in
            let reset = ask.reset ? (entity as? Pool).flatMap { ask.content.resetsAt($0) } : nil
            return [Reading(title: "Name", value: ask.short ? entity.short : entity.name, caption: reset.map { "resets \(ask.content.moment($0))" }, help: entity.name)]
        }
    }
}

/// One choice a metric offers in the inspector, kept in its `options` under its key. With nothing
/// stored, or something this surface does not offer, it takes the fallback.
struct BlockSetting: Identifiable {
    enum Key: String {
        case look, count, number, word, name, days, legend, reset, window, accounts
    }

    struct Choice: Hashable {
        let value: String
        let label: String
    }

    let key: Key
    let title: String
    let choices: [Choice]
    let fallback: (Block) -> String
    var id: Key { key }

    /// Whether the choices are a plain on and off, drawn as a switch.
    var isSwitch: Bool { choices.map(\.value) == ["on", "off"] }

    static func toggle(_ key: Key, _ title: String, _ fallback: @escaping (Block) -> Bool) -> BlockSetting {
        BlockSetting(key: key, title: title, choices: [.init(value: "on", label: "On"), .init(value: "off", label: "Off")]) { fallback($0) ? "on" : "off" }
    }
}

/// One metric of a block as a surface shows it: the block's choices where they fit, and what
/// follows from the metric and the block's width everywhere else.
@MainActor
struct MetricUse: Identifiable {
    let block: Block
    nonisolated let index: Int
    let surface: Surface
    nonisolated var id: Int { index }

    var shown: Block.Shown { block.shows[index] }
    var info: MetricInfo? { MetricInfo.of(shown.metric, about: block.subject.topic) }
    private var inBar: Bool { surface == .menuBar }
    private var inRow: Bool { block.isList && !inBar }

    var settings: [BlockSetting] {
        guard let info else { return [] }
        if info.place == .name {
            let short = BlockSetting(key: .name, title: "Name", choices: [.init(value: "short", label: "Short"), .init(value: "full", label: "Full")]) { $0.width == .compact ? "short" : "full" }
            return inBar ? [short] : info.switches
        }
        if inRow, info.place != .end { return [] }
        var settings: [BlockSetting] = []
        if let counts = info.counts {
            settings.append(BlockSetting(key: .count, title: "Counts", choices: [.init(value: "up", label: counts.up), .init(value: "down", label: counts.down)]) { _ in info.countsDown ? "down" : "up" })
        }
        if let window = info.window {
            let choices = [WindowSelection.all, .automatic, .weekly, .short, .tightest].map { BlockSetting.Choice(value: $0.rawValue, label: $0.label) }
            settings.append(BlockSetting(key: .window, title: "Limit", choices: choices) { _ in (inBar ? window : .all).rawValue })
        }
        let looks = info.looks(on: surface)
        if looks.count > 1 {
            settings.append(BlockSetting(key: .look, title: "Look", choices: looks) { fallbackLook(info, $0).rawValue })
        }
        if info.choosesDays, !inBar {
            settings.append(BlockSetting(key: .days, title: "Days", choices: [.init(value: "7", label: "1 week"), .init(value: "14", label: "2 weeks")]) { $0.width == .wide ? "14" : "7" })
        }
        settings.append(.toggle(.number, "Number") { _ in inBar || inRow || info.showsNumber })
        if inBar { settings.append(.toggle(.word, "Word") { $0.width == .wide && info.topic == .budget }) }
        return settings + (inBar ? [] : inRow ? info.rowSwitches : info.switches)
    }

    private func fallbackLook(_ info: MetricInfo, _ block: Block) -> Look {
        if inRow { return info.shapes.contains { $0.looks.contains(.bar) } ? .bar : .none }
        if inBar { return block.width == .compact && info.barLook != .icon ? .none : info.barLook }
        return block.width == .wide ? info.wideLook : info.look
    }

    /// The choice for `key`: the stored one when it is offered here, the fallback otherwise. Nil
    /// when the metric has no such setting here.
    func choice(_ key: BlockSetting.Key) -> String? {
        guard let setting = settings.first(where: { $0.key == key }) else { return nil }
        if let stored = shown.options[key.rawValue], setting.choices.contains(where: { $0.value == stored }) { return stored }
        return setting.fallback(block)
    }

    /// A number is always there when no graph is, so a metric never disappears.
    func isOn(_ key: BlockSetting.Key) -> Bool {
        let choice = choice(key)
        return choice == "on" || (key == .number && choice != nil && look == .none)
    }
    /// Whether a list row gives each limit a line of its own, with its name, amount and reset.
    var listsLimits: Bool { inRow && choice(.window) == WindowSelection.all.rawValue && isOn(.number) }
    var look: Look { choice(.look).flatMap(Look.init) ?? .none }

    func readings(of entity: any BlockEntity, _ content: MenuContent) -> [Reading] {
        let limits = inRow ? block.uses(on: surface).filter(\.listsLimits) : []
        return info?.readings(of: entity, MetricInfo.Ask(
            content: content,
            down: choice(.count) == "down",
            window: choice(.window).flatMap(WindowSelection.init) ?? .primary,
            days: choice(.days).flatMap { Int($0) } ?? 7,
            short: inBar ? choice(.name) == "short" : block.width == .compact,
            reset: isOn(.reset),
            inRow: inRow,
            besideLimits: !limits.isEmpty,
            byAccount: limits.contains { $0.isOn(.accounts) }
        )) ?? []
    }

    /// What the reading's graph draws in the chosen look, or in the next one its data allows.
    func figure(_ reading: Reading) -> Figure? {
        guard let info else { return nil }
        switch look {
        case .none: return nil
        case .icon: return .icon(info.symbol, color: reading.tone == .plain ? .secondary : reading.tone.text)
        default: return reading.graph[look] ?? info.looks(on: surface).lazy.compactMap { Look(rawValue: $0.value).flatMap { reading.graph[$0] } }.first
        }
    }

    /// The text that goes with the number in the menu bar: its word when asked, else its short unit.
    func suffix(_ reading: Reading) -> String {
        (isOn(.word) ? reading.unit.map { " \($0)" } : nil) ?? reading.barUnit ?? ""
    }
}

@MainActor
extension Block {
    /// The block's metrics as `surface` shows them, without those this version does not know.
    func uses(on surface: Surface) -> [MetricUse] {
        shows.indices.map { MetricUse(block: self, index: $0, surface: surface) }.filter { use in
            guard let info = use.info else { return false }
            // The accounts behind every budget have room in a menu's list, not in the menu bar.
            return !(surface == .menuBar && subject == .each(.budget) && [.provider, .plan].contains(info.metric))
        }
    }

    /// Whether it always takes a menu row of its own.
    var takesRow: Bool {
        isList || uses(on: .menu).contains { $0.info?.showsNumber == false }
    }

    /// How the studio names, explains and pictures the block.
    var face: (title: String, summary: String, symbol: String) {
        if isList, let topic = subject.topic { return (topic.listTitle, topic.listSummary, topic.symbol) }
        guard let info = uses(on: .menu).first?.info else {
            return (shows.first?.metric.rawValue ?? "Empty block", "Made by a newer hubbar; kept as it is.", "questionmark.square.dashed")
        }
        return (shows.compactMap { MetricInfo.of($0.metric, about: subject.topic)?.title }.joined(separator: " and "), info.summary, info.symbol)
    }
}

extension Block.Topic {
    /// The title over a list of them.
    var listTitle: String {
        switch self {
        case .budget: "Budgets"
        case .machine: "Machines"
        case .credit: "Credits"
        case .account: "Accounts"
        }
    }

    var listSummary: String {
        switch self {
        case .budget: "Every budget in a row, with its accounts and all their limits."
        case .machine: "Every machine in a row, with the numbers you pick."
        case .credit: "Every credit account in a row, with its balance and how long it lasts."
        case .account: "Every account in a row, with its quota windows."
        }
    }

    var symbol: String {
        switch self {
        case .budget: "square.stack.3d.up"
        case .machine: "desktopcomputer"
        case .credit: "creditcard"
        case .account: "person.2"
        }
    }

    /// What one of them is called, in the middle of a sentence.
    var noun: String {
        switch self {
        case .budget: "budget"
        case .machine: "machine"
        case .credit: "credit account"
        case .account: "account"
        }
    }
}
