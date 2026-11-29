import HubbarCore
import SwiftUI

/// The ways a block can draw its idea. Each kind offers the ones that fit its data.
enum Look: String, CaseIterable {
    case none, bar, ring, dial, line, columns, symbol, dot, numbers

    var title: String {
        switch self {
        case .none: "None"
        case .bar: "Bar"
        case .ring: "Ring"
        case .dial: "Dial"
        case .line: "Line"
        case .columns: "Columns"
        case .symbol: "Symbol"
        case .dot: "Dot"
        case .numbers: "Numbers"
        }
    }
}

/// One choice a kind offers in the editor's inspector, kept in the block's `options` under its
/// key. A block with nothing stored takes the fallback, which follows its width, so a layout saved
/// before these settings existed keeps its look.
struct BlockSetting: Identifiable {
    enum Key: String {
        case look, count, number, word, name, days, legend, reset, answer, plan, mark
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
}

extension Block {
    /// The block's choice for `key` on `surface`: the stored one when the kind offers it there,
    /// the fallback otherwise. Nil when the kind has no such setting there.
    func choice(_ key: BlockSetting.Key, on surface: Surface) -> String? {
        guard let setting = BlockSettings.of(kind, on: surface).first(where: { $0.key == key }) else { return nil }
        if let stored = options[key.rawValue], setting.choices.contains(where: { $0.value == stored }) { return stored }
        return setting.fallback(self)
    }

    func look(on surface: Surface) -> Look {
        choice(.look, on: surface).flatMap(Look.init) ?? .none
    }

    /// Whether the number counts what is left rather than what is used.
    func countsDown(on surface: Surface) -> Bool {
        choice(.count, on: surface) == "down"
    }

    func isOn(_ key: BlockSetting.Key, on surface: Surface) -> Bool {
        choice(key, on: surface) == "on"
    }
}

/// Which settings each kind offers, on the menu bar and in the menu and pop-up.
enum BlockSettings {
    static func of(_ kind: Block.Kind, on surface: Surface) -> [BlockSetting] {
        surface == .menuBar ? menuBar(kind) : menu(kind)
    }

    private static func menu(_ kind: Block.Kind) -> [BlockSetting] {
        switch kind {
        case .name: [toggle(.reset, "Reset time") { $0.width == .wide }]
        case .used: [count("Used", "Left", up: true), look([.bar, .ring, .dial, .none], .bar)]
        case .outlook: [count("Used by reset", "Spare", up: false), look([.bar, .ring, .dial, .none]) { $0.width == .wide ? .none : .bar }]
        case .pace: [look([.bar, .ring, .none], .bar)]
        case .perDay: [look([.bar, .ring, .none], .bar)]
        case .today: [look([.line, .bar, .ring, .none], .line)]
        case .spend: [look([.line, .columns, .none], .line)]
        case .models: [look([.bar, .ring, .none], .bar), toggle(.legend, "Legend") { $0.width == .wide }]
        case .chance: [count("Runs out", "Lasts", up: true), look([.bar, .ring, .dial, .none], .bar)]
        case .reset: [count("Time", "Countdown", up: true), look([.bar, .ring, .none], .bar)]
        case .days: [look([.columns, .line, .none], .columns), days]
        case .pastDays: [look([.columns, .line, .none], .columns), days]
        case .gauge: [look([.symbol, .dial, .dot], .symbol)]
        case .pools: [
            look([.bar, .ring], .bar),
            BlockSetting(key: .answer, title: "Shows", choices: [.init(value: "outlook", label: "Outlook"), .init(value: "used", label: "Used"), .init(value: "left", label: "Left")]) { _ in "outlook" },
        ]
        case .accounts: [look([.ring, .bar, .numbers], .ring), toggle(.plan, "Plan") { _ in true }, toggle(.mark, "Provider mark") { _ in true }]
        default: []
        }
    }

    /// In the menu bar every reading can show a small shape, its number, and its word; the old
    /// widths map onto them: compact is the number alone, regular adds the shape, wide the word.
    private static func menuBar(_ kind: Block.Kind) -> [BlockSetting] {
        let text = [toggle(.number, "Number") { _ in true }, toggle(.word, "Word") { $0.width == .wide }]
        func shape(_ looks: [Look], _ fallback: Look) -> BlockSetting {
            look([.none] + looks) { $0.width == .compact ? .none : fallback }
        }
        return switch kind {
        case .name: [BlockSetting(key: .name, title: "Name", choices: [.init(value: "short", label: "Short"), .init(value: "full", label: "Full")]) { $0.width == .compact ? "short" : "full" }]
        case .gauge: [look([.symbol, .dial, .dot], .symbol)]
        case .used: [count("Used", "Left", up: true), shape([.bar, .ring, .dial], .bar)] + text
        case .outlook: [count("Used by reset", "Spare", up: false), shape([.bar, .ring, .dial], .bar)] + text
        case .pace: [shape([.bar, .ring], .bar)] + text
        case .perDay: [shape([.bar, .ring], .none)] + text
        case .today: [shape([.bar, .ring], .bar)] + text
        case .spend: [shape([.line, .columns], .line)] + text
        case .models: [shape([.bar, .ring], .bar)] + text
        case .chance: [count("Runs out", "Lasts", up: true), shape([.ring, .bar, .dial], .ring)] + text
        case .reset: [count("Time", "Countdown", up: true), shape([.ring, .bar], .ring)] + text
        case .days, .pastDays: [shape([.columns, .line], .columns)] + text
        default: []
        }
    }

    private static func look(_ looks: [Look], _ fallback: Look) -> BlockSetting {
        look(looks) { _ in fallback }
    }

    private static func look(_ looks: [Look], _ fallback: @escaping (Block) -> Look) -> BlockSetting {
        BlockSetting(key: .look, title: "Look", choices: looks.map { .init(value: $0.rawValue, label: $0.title) }) { fallback($0).rawValue }
    }

    private static func count(_ up: String, _ down: String, up isUp: Bool) -> BlockSetting {
        BlockSetting(key: .count, title: "Counts", choices: [.init(value: "up", label: up), .init(value: "down", label: down)]) { _ in isUp ? "up" : "down" }
    }

    private static func toggle(_ key: BlockSetting.Key, _ title: String, _ fallback: @escaping (Block) -> Bool) -> BlockSetting {
        BlockSetting(key: key, title: title, choices: [.init(value: "on", label: "On"), .init(value: "off", label: "Off")]) { fallback($0) ? "on" : "off" }
    }

    private static var days: BlockSetting { BlockSetting(key: .days, title: "Days", choices: [.init(value: "7", label: "1 week"), .init(value: "14", label: "2 weeks")]) { $0.width == .wide ? "14" : "7" } }
}
