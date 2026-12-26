/// A program as boxes and the wires between them, to draw. Only what its author named is on it, with
/// the sources it starts from and the surfaces it ends in; what is in between is in the wires.
public struct ProgramMap: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case source, value, surface }

    public struct Box: Hashable, Sendable, Identifiable {
        public let id: Int
        public let name: String
        public let kind: Kind
        /// How many steps from the sources it is, so what it needs is always further left.
        public let column: Int
        /// Its place in the column, from the top.
        public let row: Int
        /// The boxes it is worked out from.
        public let needs: [Int]
        /// Whether there is one for each entry of a list.
        public let isRepeated: Bool
    }

    public let boxes: [Box]

    /// Everything a box is worked out from, further and further back, and the box itself.
    public func behind(_ id: Int) -> Set<Int> {
        let needs = Dictionary(uniqueKeysWithValues: boxes.map { ($0.id, $0.needs) })
        var found: Set<Int> = [], queue = [id]
        while let next = queue.popLast() { if found.insert(next).inserted { queue += needs[next] ?? [] } }
        return found
    }
}

public extension Graph {
    var map: ProgramMap {
        // A surface is worth a box also when it shows a value that has a name.
        let shown = Dictionary(outputs.map { ($0.value, $0.key) }) { min($0, $1) }
        func kind(_ id: NodeID) -> ProgramMap.Kind? {
            if shown[id] != nil { return .surface }
            if case .source = nodes[id].operation { return .source }
            // A name with a dot is from inside a function, which is a detail of what called it.
            return names[id].map { $0.contains(".") || $0.contains("[") } == false ? .value : nil
        }
        // For each node the boxes reached through what has none. Inputs come first, so one pass does it.
        var reached: [Set<NodeID>] = [], column: [NodeID: Int] = [:], needs: [NodeID: [NodeID]] = [:]
        for (id, node) in nodes.enumerated() {
            let behind = (node.inputs + (node.each.map { [$0] } ?? [])).reduce(into: Set<NodeID>()) { $0.formUnion(reached[$1]) }
            guard kind(id) != nil else {
                reached.append(behind)
                continue
            }
            needs[id] = behind.sorted()
            column[id] = (behind.compactMap { column[$0] }.max() ?? -1) + 1
            reached.append([id])
        }
        // Each box beside what it needs, so wires cross little.
        var row: [NodeID: Int] = [:], boxes: [ProgramMap.Box] = []
        for (place, members) in Dictionary(grouping: column.keys, by: { column[$0] ?? 0 }).sorted(by: { $0.key < $1.key }) {
            func height(_ id: NodeID) -> Double {
                let rows = (needs[id] ?? []).compactMap { row[$0] }
                return rows.isEmpty ? Double(id) : Double(rows.reduce(0, +)) / Double(rows.count)
            }
            for (index, id) in members.sorted(by: { (height($0), $0) < (height($1), $1) }).enumerated() {
                row[id] = index
                let name = if case let .source(source, _) = nodes[id].operation { source } else { shown[id] ?? names[id] ?? "n\(id)" }
                boxes.append(.init(id: id, name: name, kind: kind(id) ?? .value, column: place, row: index, needs: needs[id] ?? [], isRepeated: nodes[id].each != nil))
            }
        }
        return ProgramMap(boxes: boxes)
    }

    /// What a box of the map holds, for each entry it was worked out for.
    func readings(of box: ProgramMap.Box, in frame: Frame) -> [(path: EntryPath, reading: Reading)] {
        (frame.paths(of: box.id) ?? [[]]).map { ($0, frame[box.id, $0]) }
    }

    func why(_ box: ProgramMap.Box, _ path: EntryPath, in frame: Frame) -> Reason { why(box.id, path, in: frame) }
}
