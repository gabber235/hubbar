extension Block {
    /// What a budget's panel says about its limits: each of them, and the resets saved up.
    static func limits(in panel: String) -> [Block] {
        [Block(id: "\(panel)-limits", .used, width: .wide), Block(id: "\(panel)-saved-resets", .savedResets, width: .wide)]
    }
}

extension Layout {
    /// Brings a layout from before version 4 to where every limit shows by default. Those versions
    /// wrote their defaults into the file, so rows exactly as they came are not a choice and take
    /// the new default; anything else stays. Blocks are only added where nobody could have removed
    /// them: to budget panels that say nothing about limits yet.
    mutating func showEveryLimit() {
        for item in items.indices {
            for column in items[item].columns.indices {
                for block in items[item].columns[column].blocks.indices {
                    items[item].columns[column].blocks[block].showEveryLimit()
                }
            }
        }
        for panel in hoverPanels.indices {
            for block in hoverPanels[panel].blocks.indices { hoverPanels[panel].blocks[block].showEveryLimit() }
            let blocks = hoverPanels[panel].blocks
            // A panel without blocks is one that was turned off.
            guard hoverPanels[panel].trigger == .pool, !blocks.isEmpty,
                  !blocks.contains(where: { $0.subject.topic == .budget && $0.shows.contains { $0.metric == .used } }) else { continue }
            let afterName = blocks.firstIndex { $0.shows.contains { $0.metric == .name } }.map { $0 + 1 } ?? 0
            hoverPanels[panel].blocks.insert(contentsOf: Block.limits(in: hoverPanels[panel].id), at: afterName)
        }
    }
}

private extension Block {
    mutating func showEveryLimit() {
        switch subject {
        case .each(.budget) where shows == [Shown(.outlook, ["look": "bar"])]:
            shows = Topic.budget.rowMetrics
        case .each(.account):
            shows = shows.map { $0 == Shown(.used, ["look": "ring", "window": "all", "number": "off"]) ? Shown(.used) : $0 }
        default: break
        }
    }
}
