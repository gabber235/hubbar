import Foundation
import HubbarCore
import HubbarProgram

/// Writes a menu bar item of the studio as a program that shows the same things, to go on from
/// there. The layout itself stays as it is.
public struct LayoutMove {
    /// The item's id in the layout.
    public let item: String
    /// A name for the program.
    public let name: String
    public let text: String
    /// What the program shows another way or not at all, in words.
    public let leftOut: [String]

    public static func all(_ layout: Layout, _ sources: [SourceConfig]) -> [LayoutMove] {
        var names: Set<String> = []
        return layout.items.map { item in
            var writer = Writer(item: item, panels: layout.hoverPanels, sources: sources)
            let plain = item.name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
            var name = String(plain).split(separator: "-").joined(separator: "-")
            if name.isEmpty { name = "item" }
            while !names.insert(name).inserted { name += "-2" }
            let text = writer.write(as: name)
            return LayoutMove(item: item.id, name: name, text: text, leftOut: writer.leftOut)
        }
    }

    private struct Writer {
        let item: MenuBarEntry
        let panels: [HoverPanelLayout]
        let sources: [SourceConfig]
        private(set) var leftOut: [String] = []
        /// What each entry of a topic gives, by topic: the field and how it is worked out.
        private var fields: [Block.Topic: [(name: String, value: String)]] = [:]

        init(item: MenuBarEntry, panels: [HoverPanelLayout], sources: [SourceConfig]) {
            self.item = item
            self.panels = panels
            self.sources = sources
        }

        mutating func write(as name: String) -> String {
            let bar = item.menuBar.flatMap { block in block.shows.compactMap { part($0, block, inBar: true) } }
            let columns = item.columns.enumerated().map { index, column in
                (title: column.title.flatMap { $0.isEmpty ? nil : $0 }, views: pairs(column.blocks))
            }.filter { !$0.views.isEmpty }
            if item.presentation == .pages, columns.count > 1 { leftOut.append("pages: the columns stand side by side") }

            var text = "// Written from the studio's \(Self.quoted(item.name)) by hubbarctl move. The functions are in: hubbarctl example blocks\nuse \"std\"\nuse \"blocks\"\n\n"
            text += loops()
            text += "\nshow \"bar.\(name)\" = \(Self.list("row", bar.isEmpty ? ["label(\(Self.quoted(item.name)))"] : bar, ""))\n"
            let menus = columns.map { column in Self.list("column", (column.title.map { ["label(\(Self.quoted($0)), style: \"strong\")"] } ?? []) + column.views, "  ") }
            if !menus.isEmpty { text += "\nshow \"menu.\(name)\" = \(menus.count == 1 ? menus[0] : Self.list("columns", menus, ""))\n" }
            return text
        }

        /// Blocks of half the width stand two by two.
        private mutating func pairs(_ blocks: [Block]) -> [String] {
            var views: [String] = [], half: String?
            for block in blocks {
                let parts = drawn(of: block)
                guard !parts.isEmpty else { continue }
                let view = parts.count == 1 ? parts[0] : "column([\(parts.joined(separator: ", "))])"
                if block.width == .wide || block.isList {
                    if let first = half { views.append(first) }
                    half = nil
                    views.append(view)
                } else if let first = half {
                    views.append("grid([\(first), \(view)], across: 2)")
                    half = nil
                } else { half = view }
            }
            return views + [half].compactMap(\.self)
        }

        private mutating func drawn(of block: Block) -> [String] {
            // A list has one line for each, which says most of it at once.
            if block.isList, block.subject.topic == .budget {
                let onLine: Set<Metric> = [.name, .provider, .plan, .savedResets, .outlook, .used]
                let others = block.shows.filter { !onLine.contains($0.metric) }
                for shown in block.shows where onLine.contains(shown.metric) { tellChoices(of: shown, .budget, inBar: false, onLine: true) }
                let line = place("line", "budget_line(name, budget, clock)", block, in: .budget)
                return [line] + others.compactMap { part($0, block, inBar: false) }
            }
            return block.shows.compactMap { part($0, block, inBar: false) }
        }

        /// One metric as the view it becomes, or nil when there is none for it.
        private mutating func part(_ shown: Block.Shown, _ block: Block, inBar: Bool) -> String? {
            guard let topic = block.subject.topic, let call = Self.call(shown, topic, inBar: inBar) else {
                leftOut.append("\(shown.metric.rawValue) \(inBar ? "in the menu bar" : "in the menu"), about \(block.subject.text)")
                return nil
            }
            tellChoices(of: shown, topic, inBar: inBar)
            return place(shown.metric.rawValue + (inBar ? "_bar" : ""), call, block, in: topic)
        }

        /// Names every choice made for a metric that the program does not follow.
        private mutating func tellChoices(of shown: Block.Shown, _ topic: Block.Topic, inBar: Bool, onLine: Bool = false) {
            // A list that says what every new one does chose nothing itself.
            let usual = onLine ? topic.rowMetrics.first { $0.metric == shown.metric }?.options ?? [:] : [:]
            for (key, value) in shown.options.sorted(by: { $0.key < $1.key }) where usual[key] != value {
                let isKept = switch (topic, shown.metric, key, value) {
                case (.budget, .used, "count", _): inBar || (!onLine && value == "up")
                case (.budget, .used, "window", "short"): !inBar && !onLine
                case (.machine, .cpu, "look", "bar"), (.machine, .cpu, "look", "line"), (.machine, .memory, "look", "bar"), (.machine, .memory, "look", "line"), (.machine, .disk, "look", "bar"): !inBar
                case (.budget, .used, "look", "bar"), (.budget, .outlook, "look", "bar"): !inBar
                default: false
                }
                if !isKept { leftOut.append("the choice \(key): \(value) of \(shown.metric.rawValue)\(inBar ? " in the menu bar" : ""), which has the usual one") }
            }
        }

        /// Has each entry of the topic give `value`, and gives the view of those the block is about.
        private mutating func place(_ name: String, _ value: String, _ block: Block, in topic: Block.Topic) -> String {
            var value = value
            let entry = topic.rawValue
            if !name.hasSuffix("_bar"), !isInPanel, let panel = panel(for: block, topic) {
                isInPanel = true
                let inside = panel.blocks.flatMap { block in block.shows.compactMap { shown in Self.call(shown, topic, inBar: false) } }
                isInPanel = false
                if !inside.isEmpty {
                    let detail = field("panel_" + Self.word(panel.name), Self.list("column", inside, "    "), in: topic)
                    value = "hover(\(value), \(detail))"
                }
            }
            let view = field(name, value, in: topic)
            let rows = entry + "_views"
            switch block.subject {
            case .each: return "views(\(rows), \"\(view)\")"
            case let .one(_, id):
                let test = topic == .machine ? "name == \(Self.quoted(machine(id)))" : "text(\(entry), \"id\") == \(Self.quoted(id))"
                return "views(only(\(rows), \"\(field("is_" + Self.word(id), test, in: topic))\"), \"\(view)\")"
            case .all:
                leftOut.append("all \(entry)s added up: each stands on its own")
                return "views(\(rows), \"\(view)\")"
            default: return "views(only(\(rows), \"\(field("followed", "name == \(entry)_followed", in: topic))\"), \"\(view)\")"
            }
        }

        private var isInPanel = false

        private func panel(for block: Block, _ topic: Block.Topic) -> HoverPanelLayout? {
            guard case .each = block.subject, let id = block.hoverPanelID ?? item.defaultHoverID else { return nil }
            return panels.first { $0.id == id && ($0.trigger.topic ?? topic) == topic }
        }

        /// The name of a field that is worked out this way, a new one when there is none yet.
        private mutating func field(_ name: String, _ value: String, in topic: Block.Topic) -> String {
            var all = fields[topic] ?? [], name = "its_" + name, number = 2
            if let known = all.first(where: { $0.value == value }) { return known.name }
            while all.contains(where: { $0.name == name }) { (name, number) = ("\(name)_\(number)", number + 1) }
            all.append((name, value))
            fields[topic] = all
            return name
        }

        /// The lists at the top: what is read, which one is followed, and what each entry gives.
        private func loops() -> String {
            var text = ""
            if fields.values.joined().contains(where: { $0.value.contains("clock") }) { text += "let clock = now(every: 1m)\n" }
            for (topic, plural, every) in [(Block.Topic.budget, "budgets", "1m"), (.machine, "machines", "10s"), (.credit, "credits", "5m")] {
                guard let given = fields[topic] else { continue }
                let one = topic.rawValue
                text += "let \(plural) = source(\"\(plural)\", every: \(every))\n"
                if topic == .machine, given.contains(where: { $0.value.contains("machine_past") }) {
                    text += """
                    let machine_past = for name, points in source("machine-history", every: 1m) {
                      let rows = for place, point in list(points, "") { give cpu: number(point, "cpu"), memory: number(point, "memory") }
                      give cpu: chart(rows, "cpu"), memory: chart(rows, "memory")
                    }

                    """
                }
                if given.contains(where: { $0.name == "its_followed" }) {
                    if topic == .budget {
                        text += "let budget_order = for name, budget in budgets { give first: in_use_first(budget) }\nlet budget_followed = highest(budget_order, \"first\")\n"
                    } else {
                        let first = sources.first { $0.enabled && $0.kind == (topic == .machine ? .machine : .cloudCredits) }
                        text += "let \(one)_followed = \(Self.quoted(first?.displayName ?? ""))\n"
                    }
                }
                text += "let \(one)_views = for name, \(one) in \(plural) {\n"
                text += given.map { "  let \($0.name) = \($0.value)\n" }.joined()
                text += "  give \(given.map { "\($0.name): \($0.name)" }.joined(separator: ", "))\n}\n"
            }
            return text
        }

        private func machine(_ id: String) -> String { sources.first { $0.id == id }?.displayName ?? id }

        // MARK: Words

        private static func call(_ shown: Block.Shown, _ topic: Block.Topic, inBar: Bool) -> String? {
            let look = shown.options["look"], isLine = look == "line"
            if shown.metric == .name { return "label(\"{}\", name, style: \"strong\")" }
            switch (topic, shown.metric, inBar) {
            case (.budget, .used, true): return shown.options["count"] == "down" ? "bar_left(budget)" : "bar_used(budget)"
            case (.budget, .outlook, true): return "bar_outlook(budget)"
            case (.machine, .cpu, true): return "bar_stat(\"cpu\", number(machine, \"cpu_percent\"), 80, 95)"
            case (.machine, .memory, true): return "bar_stat(\"memorychip\", memory_share(machine), 80, 90)"
            case (.machine, .disk, true): return "bar_stat(\"internaldrive\", fullest_disk(machine), 85, 95)"
            case (.credit, .balance, true): return "label(\"{}\", money(number(credit, \"left\")))"
            case (_, _, true): return nil
            case (.budget, .used, _):
                let limit = shown.options["window"] == "short" ? "limit: \"5-hour\", " : ""
                return "used(budget, \(limit)clock: clock)"
            case (.budget, .outlook, _): return "outlook(budget)"
            case (.budget, .pace, _): return "pace(budget)"
            case (.budget, .perDay, _): return "per_day(budget, clock)"
            case (.budget, .today, _): return "today(budget)"
            case (.budget, .days, _): return "days_ahead(budget)"
            case (.budget, .pastDays, _): return "past_days(budget)"
            case (.budget, .spend, _): return "spend(budget)"
            case (.budget, .models, _): return "models(budget)"
            case (.budget, .chance, _): return "run_out_chance(budget)"
            case (.budget, .reset, _): return "resets(budget, clock)"
            case (.budget, .savedResets, _): return "saved_resets(budget, clock)"
            case (.budget, .provider, _): return "when_reported(text(budget, \"provider\"), note(text(budget, \"provider\")))"
            case (.budget, .plan, _): return "when_reported(text(budget, \"plan\"), note(text(budget, \"plan\")))"
            case (.machine, .cpu, _): return look == "bar" ? "processor(machine, gauge(number(machine, \"cpu_percent\")))" : "processor(machine, pick(name, machine_past, \"cpu\"))"
            case (.machine, .memory, _): return isLine ? "memory_line(machine, pick(name, machine_past, \"memory\"))" : "memory(machine)"
            case (.machine, .disk, _): return "disks(machine)"
            case (.machine, .network, _): return "network(machine)"
            case (.machine, .threads, _): return "threads(machine)"
            case (.machine, .processes, _): return "processes(machine)"
            case (.credit, .balance, _): return "balance(credit)"
            case (.credit, .runway, _): return "runway(credit)"
            case (.credit, .spend, _): return "month(credit)"
            case (.credit, .burn, _): return "burn(credit)"
            case (.credit, .breakdown, _): return "breakdown(credit)"
            default: return nil
            }
        }

        private static func word(_ text: String) -> String { String(text.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }) }
        private static func quoted(_ text: String) -> String { "\"\(text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\"" }
        private static func list(_ word: String, _ parts: [String], _ indent: String) -> String {
            parts.count == 1 ? "\(word)([\(parts[0])])" : "\(word)([\n\(parts.map { "\(indent)  \($0)" }.joined(separator: ",\n"))\n\(indent)])"
        }
    }
}
