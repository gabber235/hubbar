extension Block {
    /// What a budget's panel says about its limits: each of them, and the resets saved up.
    static func limits(in panel: String) -> [Block] {
        [everyLimit(in: panel), savedResets(in: panel)]
    }

    fileprivate static func everyLimit(in panel: String) -> Block { Block(id: "\(panel)-limits", .used, width: .wide) }
    fileprivate static func savedResets(in panel: String) -> Block { Block(id: "\(panel)-saved-resets", .savedResets, width: .wide) }
}

extension Layout {
    /// Brings a layout from before version 4 to where every limit shows by default. Those versions
    /// wrote their defaults into the file, so rows exactly as they came are not a choice and take
    /// the new default; anything else stays. A budget panel that says nothing about limits gets
    /// them. Saved resets are new in version 4, so no panel is without them by choice: each gets
    /// them, after its limits.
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
            // A panel without blocks is one that was turned off.
            guard hoverPanels[panel].trigger == .pool, !hoverPanels[panel].blocks.isEmpty else { continue }
            hoverPanels[panel].blocks.addLimits(in: hoverPanels[panel].id)
        }
    }
}

private extension [Block] {
    mutating func addLimits(in panel: String) {
        if place(of: .used) == nil {
            insert(.everyLimit(in: panel), at: place(of: .name).map { $0 + 1 } ?? 0)
        }
        if place(of: .savedResets) == nil, let limits = place(of: .used) {
            insert(.savedResets(in: panel), at: limits + 1)
        }
    }

    /// The last block that shows `metric` of a budget.
    private func place(of metric: Metric) -> Int? {
        lastIndex { $0.subject.topic == .budget && $0.shows.contains { $0.metric == metric } }
    }
}

private extension Block {
    mutating func showEveryLimit() {
        switch subject {
        case .each(.budget) where shows == [Shown(.outlook, ["look": "bar"])]:
            shows = [Shown(.outlook, ["look": "bar"]), Shown(.used)]
        case .each(.account):
            shows = shows.flatMap { $0 == Shown(.used, ["look": "ring", "window": "all", "number": "off"]) ? [Shown(.savedResets), Shown(.used)] : [$0] }
        default: break
        }
    }
}
