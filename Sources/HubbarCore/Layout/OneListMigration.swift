extension Layout {
    /// Brings a layout from version 4 to where each limit is said once. Version 4 listed the same
    /// limits under Budgets and again under Accounts; the list of budgets now names the accounts
    /// with their plans and limits itself. Rows exactly as version 4 made them take the new default,
    /// and beside such a list of budgets an equally untouched list of accounts goes, since every
    /// word of it is in the other. Anything a person changed stays.
    mutating func sayEachLimitOnce() {
        for item in items.indices {
            for column in items[item].columns.indices { items[item].columns[column].blocks.sayEachLimitOnce() }
        }
        for panel in hoverPanels.indices { hoverPanels[panel].blocks.sayEachLimitOnce() }
    }
}

private extension [Block] {
    mutating func sayEachLimitOnce() {
        var namesAccounts = false
        for index in indices {
            switch self[index].subject {
            case .each(.budget) where self[index].shows == Self.budgetRow:
                self[index].shows = Block.Topic.budget.rowMetrics
                namesAccounts = true
            case .each(.machine) where self[index].shows == Self.machineRow:
                self[index].shows = Block.Topic.machine.rowMetrics
            // The name's reset is the reset of a limit that is listed right below it.
            case .follow(.budget) where self[index].shows == [.init(.name)] && self[index].width == .wide && contains(where: \.listsEveryLimit):
                self[index].shows = [.init(.name, ["reset": "off"])]
            default: break
            }
        }
        if namesAccounts {
            removeAll { $0.subject == .each(.account) && $0.shows == Self.accountRow && $0.width == .wide && $0.hoverPanelID == nil }
        }
    }

    /// The rows as version 4 made them.
    static var budgetRow: [Block.Shown] { [.init(.outlook, ["look": "bar"]), .init(.used)] }
    static var accountRow: [Block.Shown] { [.init(.provider), .init(.plan), .init(.savedResets), .init(.used)] }
    static var machineRow: [Block.Shown] { [.init(.threads), .init(.cpu, ["look": "bar"]), .init(.memory, ["look": "bar"]), .init(.disk, ["look": "none"])] }
}

private extension Block {
    var listsEveryLimit: Bool {
        subject == .follow(.budget) && shows.contains { $0.metric == .used && ($0.options["window"] ?? "all") == "all" }
    }
}
