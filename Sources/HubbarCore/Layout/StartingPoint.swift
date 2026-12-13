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
            let pool = Block.Subject.pool(budget.id)
            let itemID = Self.place(
                name: "Claude",
                menuBar: [Block(kind: .name, subject: pool, width: .compact), Block(kind: .outlook, subject: pool, width: .regular)],
                menu: [
                    Block(kind: .outlook, subject: pool, width: .wide),
                    Block(kind: .pace, subject: pool, width: .regular),
                    Block(kind: .perDay, subject: pool, width: .regular),
                    Block(kind: .pools, width: .wide),
                    Block(kind: .accounts, width: .wide),
                ],
                in: &layout
            )
            return Setup(sources: [hub], budgets: [budget], layout: layout, itemID: itemID)
        case .machines:
            let mac = SourceConfig(id: "this-mac", kind: .machine, name: thisMac, options: ["url": "http://localhost:9410"])
            let machine = Block.Subject.machine(mac.id)
            let itemID = Self.place(
                name: thisMac,
                menuBar: [Block(kind: .machineCPU, subject: machine, width: .compact), Block(kind: .machineMemory, subject: machine, width: .compact)],
                menu: [
                    Block(kind: .machineCPU, subject: machine, width: .wide),
                    Block(kind: .machineMemory, subject: machine, width: .wide),
                    Block(kind: .machineDisk, subject: machine, width: .wide),
                    Block(kind: .machineProcesses, subject: machine, width: .wide),
                    Block(kind: .machines, width: .wide),
                ],
                in: &layout
            )
            return Setup(sources: [mac], budgets: [], layout: layout, itemID: itemID)
        case .credits:
            let openRouter = SourceConfig(id: "openrouter", kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"])
            let account = Block.Subject.creditAccount(openRouter.id)
            let itemID = Self.place(
                name: "Credits",
                menuBar: [Block(kind: .creditBalance, subject: account, width: .compact)],
                menu: [
                    Block(kind: .creditBalance, subject: account, width: .wide),
                    Block(kind: .creditBurn, subject: account, width: .wide),
                    Block(kind: .creditBreakdown, subject: account, width: .wide),
                ],
                in: &layout
            )
            return Setup(sources: [openRouter], budgets: [], layout: layout, itemID: itemID)
        }
    }

    /// Fills the untouched first item, or adds a new one, and returns its id.
    private static func place(name: String, menuBar: [Block], menu: [Block], in layout: inout Layout) -> String {
        let standard = Layout.standard.items[0]
        if layout.items.count == 1, layout.items[0] == standard {
            layout.items[0].name = name
            layout.items[0].menuBar = menuBar
            layout.items[0].columns = [MenuColumn(id: "col-1", blocks: menu)]
            return layout.items[0].id
        }
        return layout.addMenuBarItem(name: name, menuBar: menuBar, blocks: menu)
    }
}
