import Foundation

/// A ready made start for an empty studio: the sources, budget and menu bar item for one thing to
/// keep an eye on, wired together so the canvas shows how they fit.
public enum StartingPoint: String, CaseIterable, Identifiable, Sendable {
    case aiSubscriptions, machines, credits

    public var id: Self { self }

    /// What one starting point makes: sources to add, budgets to add, and the layout with its menu
    /// bar item in place.
    public struct Setup: Equatable, Sendable {
        public var sources: [SourceConfig]
        public var budgets: [Config.Budget]
        public var layout: Layout
        /// The menu bar item the starting point made or filled.
        public var itemID: String
    }

    /// Makes this starting point on `layout`. A layout nobody changed yet gives its first menu bar
    /// item to the starting point; otherwise a new item is added beside the others.
    public func setUp(on layout: Layout, thisMac: String = "This Mac") -> Setup {
        var layout = layout
        switch self {
        case .aiSubscriptions:
            let hub = SourceConfig.cliProxy(id: "hub", url: URL(string: "https://cliproxy.example.net")!)
            let budget = Config.Budget(id: "claude", name: "Claude", short: "C", steps: [.accounts([])])
            let itemID = Self.place(name: "Claude", blocks(about: .pool(budget.id)), in: &layout)
            return Setup(sources: [hub], budgets: [budget], layout: layout, itemID: itemID)
        case .machines:
            let mac = SourceConfig(id: "this-mac", kind: .machine, name: thisMac, options: ["url": "http://localhost:9410"])
            let itemID = Self.place(name: thisMac, blocks(), in: &layout)
            return Setup(sources: [mac], budgets: [], layout: layout, itemID: itemID)
        case .credits:
            let openRouter = SourceConfig(id: "openrouter", kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"])
            let itemID = Self.place(name: "Credits", blocks(), in: &layout)
            return Setup(sources: [openRouter], budgets: [], layout: layout, itemID: itemID)
        }
    }

    /// The strip and menu of a menu bar item about this: the budget in use (or `budget`), every
    /// machine, or every credit account. Ones added later show up by themselves.
    public func blocks(about budget: Block.Subject = .inUse) -> (menuBar: [Block], menu: [Block]) {
        switch self {
        case .aiSubscriptions:
            ([Block(.name, about: budget, width: .compact), Block(.outlook, about: budget)], [
                Block(.outlook, about: budget, width: .wide),
                Block(.pace, about: budget),
                Block(.perDay, about: budget),
                Block(each: .budget),
                Block(each: .account),
            ])
        case .machines:
            ([Block(shows: [Block.Shown(.cpu), Block.Shown(.memory)], subject: .each(.machine), width: .compact)], [
                Block(each: .machine),
                Block(.cpu, about: .follow(.machine)),
                Block(.memory, about: .follow(.machine)),
                Block(.disk, about: .follow(.machine), width: .wide),
                Block(shows: [Block.Shown(.threads), Block.Shown(.processes)], subject: .follow(.machine), width: .wide),
            ])
        case .credits:
            ([Block(.balance, about: .each(.credit), width: .compact)], [
                Block(each: .credit),
                Block(.spend, about: .all(.credit)),
                Block(.burn, about: .all(.credit)),
                Block(.breakdown, about: .all(.credit), width: .wide),
            ])
        }
    }

    /// Fills the untouched first item, or adds a new one, and returns its id.
    private static func place(name: String, _ blocks: (menuBar: [Block], menu: [Block]), in layout: inout Layout) -> String {
        let standard = Layout.standard.items[0]
        if layout.items.count == 1, layout.items[0] == standard {
            layout.items[0].name = name
            layout.items[0].menuBar = blocks.menuBar
            layout.items[0].columns = [MenuColumn(id: "col-1", blocks: blocks.menu)]
            return layout.items[0].id
        }
        return layout.addMenuBarItem(name: name, menuBar: blocks.menuBar, blocks: blocks.menu)
    }
}
