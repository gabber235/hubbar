import Foundation

/// A block as files before layout version 3 wrote it: one `kind` that fixed what it showed, whom
/// it was about and which looks it had. It is read here into the block that shows the same, so
/// nothing else knows the old names.
struct LegacyBlock {
    let block: Block

    private enum CodingKeys: String, CodingKey { case id, kind, subject, width, options }

    /// Nil when the block is not written the old way.
    init?(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let kind = try container.decodeIfPresent(String.self, forKey: .kind) else { return nil }
        var options = try container.decodeIfPresent([String: String].self, forKey: .options) ?? [:]
        let hoverPanel = options.removeValue(forKey: "hoverPanel")
        let subject = try container.decodeIfPresent(String.self, forKey: .subject) ?? "inUse"
        let (topic, each, shows) = Self.meaning(of: kind, options)
        block = Block(
            id: try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString,
            shows: shows,
            subject: each ? .each(topic) : Self.subject(subject, about: topic),
            width: try container.decodeIfPresent(Block.Width.self, forKey: .width) ?? .regular,
            hoverPanelID: hoverPanel.flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    private static func meaning(of kind: String, _ options: [String: String]) -> (topic: Block.Topic, each: Bool, shows: [Block.Shown]) {
        func one(_ topic: Block.Topic, _ metrics: Metric...) -> (Block.Topic, Bool, [Block.Shown]) {
            (topic, false, metrics.enumerated().map { Block.Shown($1, $0 == 0 ? options : [:]) })
        }
        switch kind {
        case "pools": return (.budget, true, pools(options))
        case "accounts": return (.account, true, accounts(options))
        case "machines": return (.machine, true, Block.Topic.machine.rowMetrics)
        case "credits": return (.credit, true, Block.Topic.credit.rowMetrics)
        case "machineCPU": return one(.machine, .cpu)
        case "machineMemory": return one(.machine, .memory)
        case "machineDisk": return one(.machine, .disk)
        case "machineNetwork": return one(.machine, .network)
        case "machineProcesses": return one(.machine, .threads, .processes)
        case "creditBalance": return one(.credit, .balance)
        case "creditBurn": return one(.credit, .burn)
        case "creditBreakdown": return one(.credit, .breakdown)
        case "gauge":
            // The gauge was the outlook as a shape without its number.
            let look = options["look"].flatMap { ["symbol", "dial", "light", "dot"].contains($0) ? $0 : nil } ?? "symbol"
            return (.budget, false, [Block.Shown(.outlook, options.merging(["look": look, "number": "off"]) { $1 })])
        default: return one(.budget, Metric(rawValue: kind))
        }
    }

    /// A budget row drew where the budget stands and is headed, beside an answer of its own choice.
    private static func pools(_ options: [String: String]) -> [Block.Shown] {
        var rest = options
        let look = rest.removeValue(forKey: "look").flatMap { ["bar", "ring", "cells"].contains($0) ? $0 : nil } ?? "bar"
        let answer = rest.removeValue(forKey: "answer") ?? "outlook"
        let stored = rest.removeValue(forKey: "window")
        let window = stored ?? "weekly"
        let counts = answer == "used" ? "up" : answer == "left" ? "down" : nil
        func with(_ settings: [String: String]) -> [String: String] { rest.merging(settings) { $1 } }
        switch (window, counts) {
        case ("weekly", nil), ("primary", nil): return [Block.Shown(.outlook, with(["look": look]))]
        case let ("weekly", counts?), let ("primary", counts?):
            return [Block.Shown(.outlook, with(["look": look, "number": "off"])), Block.Shown(.used, ["count": counts, "look": "none"].merging(stored.map { ["window": $0] } ?? [:]) { $1 })]
        case ("all", nil):
            return [Block.Shown(.used, with(["look": look, "window": window, "number": "off"])), Block.Shown(.outlook, ["look": "none"])]
        default: return [Block.Shown(.used, with(["look": look, "window": window, "count": counts ?? "up"]))]
        }
    }

    private static func accounts(_ options: [String: String]) -> [Block.Shown] {
        var used = options
        let look = used.removeValue(forKey: "look") ?? "ring"
        let plan = used.removeValue(forKey: "plan") != "off"
        let mark = used.removeValue(forKey: "mark") != "off"
        used["window"] = used["window"] ?? "all"
        switch look {
        case "numbers": used.merge(["look": "none", "number": "on"]) { $1 }
        // A battery always held what was left.
        case "battery": used.merge(["look": "battery", "count": "down", "number": "off"]) { $1 }
        default: used.merge(["look": look, "number": "off"]) { $1 }
        }
        return (mark ? [Block.Shown(.provider)] : []) + (plan ? [Block.Shown(.plan)] : []) + [Block.Shown(.used, used)]
    }

    /// "inUse" meant the budget in use, but the first machine or credit account; a machine or
    /// credit block about anything else showed the first one too.
    private static func subject(_ text: String, about topic: Block.Topic) -> Block.Subject {
        let prefixes: [(String, Block.Topic)] = [("pool:", .budget), ("machine:", .machine), ("credit:", .credit)]
        let named = prefixes.first { text.hasPrefix($0.0) }.map { Block.Subject.one($0.1, String(text.dropFirst($0.0.count))) }
            ?? (text == "inUse" ? .follow(topic) : .pool(text))
        return topic == .budget || named.topic == topic ? named : .follow(topic)
    }
}
