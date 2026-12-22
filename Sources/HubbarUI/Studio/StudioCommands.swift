import HubbarCore
import SwiftUI

/// Each kind of thing the studio's Add menu makes, with the plain words it explains it in.
enum StudioAddKind: String, CaseIterable, Identifiable, Sendable {
    case source, budget, menuBarItem, hoverPanel, block, area, note

    var id: String { rawValue }

    var title: String {
        switch self {
        case .source: "Source"
        case .budget: "Budget"
        case .menuBarItem: "Menu bar item"
        case .hoverPanel: "Hover panel"
        case .block: "Block"
        case .area: "Area"
        case .note: "Note"
        }
    }

    var summary: String {
        switch self {
        case .source: "Where usage comes from: a hub, a CLI, a machine or credits"
        case .budget: "Accounts and credits used together or in order"
        case .menuBarItem: "Something to click in the menu bar, with its menu"
        case .hoverPanel: "Details that open when you hover a row"
        case .block: "A reading to show in a menu bar, menu or hover panel"
        case .area: "A named space that keeps boxes together"
        case .note: "A sticky note to explain something"
        }
    }

    var symbol: String {
        switch self {
        case .source: "server.rack"
        case .budget: "square.stack.3d.up"
        case .menuBarItem: "menubar.rectangle"
        case .hoverPanel: "rectangle.on.rectangle"
        case .block: "square.grid.2x2"
        case .area: "rectangle.dashed"
        case .note: "note.text"
        }
    }
}

/// What a new menu bar item can be about, in the order the Add menu lists them.
enum StudioItemChoice: String, CaseIterable, Identifiable, Sendable {
    case budgets, machines, credits, empty

    var id: Self { self }
    var title: String { rawValue.capitalized }

    /// Whose strip and menu the item starts with.
    var start: StartingPoint? {
        switch self {
        case .budgets: .aiSubscriptions
        case .machines: .machines
        case .credits: .credits
        case .empty: nil
        }
    }

    var summary: String {
        switch self {
        case .budgets: "What is left of the budget in use, and every budget"
        case .machines: "CPU and memory of every machine, with details"
        case .credits: "Every credit balance, with what they cost"
        case .empty: "Nothing yet, to fill with blocks yourself"
        }
    }

    var symbol: String {
        switch self {
        case .budgets: Block.Topic.budget.symbol
        case .machines: Block.Topic.machine.symbol
        case .credits: Block.Topic.credit.symbol
        case .empty: "square.dashed"
        }
    }
}

/// The kinds of source the Add menu offers, in the order it lists them.
enum StudioSourceChoice: CaseIterable, Identifiable, Sendable {
    case cliProxy, antigravity, machine, cloudCredits

    var id: Self { self }

    var kind: SourceConfig.Kind {
        switch self {
        case .cliProxy: .cliProxy
        case .antigravity: .antigravity
        case .machine: .machine
        case .cloudCredits: .cloudCredits
        }
    }

    var title: String {
        switch self {
        case .cliProxy: "CLIProxy hub"
        case .antigravity: "Antigravity CLI"
        case .machine: "Machine agent"
        case .cloudCredits: "Cloud credits"
        }
    }

    var summary: String {
        switch self {
        case .cliProxy: "Accounts and quotas from a CLIProxy server"
        case .antigravity: "The local agy CLI's own bookkeeping"
        case .machine: "CPU, memory and disk from hubbar-node"
        case .cloudCredits: "A credit balance, such as OpenRouter's"
        }
    }

    var symbol: String {
        switch self {
        case .cliProxy: "server.rack"
        case .antigravity: "terminal"
        case .machine: "desktopcomputer"
        case .cloudCredits: "creditcard"
        }
    }
}

/// One thing the command palette offers: a box to go to, or an action to run.
struct StudioCommand: Identifiable {
    enum Group: String, CaseIterable {
        case goTo = "Go to"
        case add = "Add"
        case act = "Do"
    }

    let id: String
    let title: String
    let detail: String
    let symbol: String
    let group: Group
    let run: () -> Void

    /// How well `query` fits a title and detail, higher is better, or nil when it does not fit.
    /// Every word typed must start a word of the title or the detail; a word starting the title
    /// counts most, so "cl sp" finds "Claude spare" ahead of things that only mention it.
    static func score(_ query: String, title: String, detail: String) -> Int? {
        let typed = words(query)
        guard !typed.isEmpty else { return 0 }
        let titleWords = words(title)
        let detailWords = words(detail)
        var total = 0
        for word in typed {
            if titleWords.contains(where: { $0.hasPrefix(word) }) {
                total += titleWords.first?.hasPrefix(word) == true ? 3 : 2
            } else if detailWords.contains(where: { $0.hasPrefix(word) }) {
                total += 1
            } else {
                return nil
            }
        }
        return total
    }

    /// The commands that fit `query`, best first, keeping their own order among equals.
    static func matching(_ query: String, in commands: [StudioCommand]) -> [StudioCommand] {
        ranked(commands, by: query, title: \.title, detail: \.detail)
    }

    /// The items whose title and detail fit `query`, best first, keeping their order among equals.
    static func ranked<Item>(_ items: [Item], by query: String, title: (Item) -> String, detail: (Item) -> String) -> [Item] {
        items.enumerated()
            .compactMap { index, item in score(query, title: title(item), detail: detail(item)).map { (index, $0, item) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            .map(\.2)
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
