import HubbarCore
import SwiftUI

/// The ways a block can draw its idea. Each kind offers the ones that fit what its data means,
/// and the menu bar only the small ones.
enum Look: String, CaseIterable {
    case none, bar, ring, dial, battery, cells, againstTime, forecast, timeline, aheadBehind, speedometer, arrow
    case compare, daysLeft, line, hours, dots, timer, strip, columns, filling, heat, total, list, symbol, light, dot, numbers

    /// The look's name in the editor; a few read better named for what they show in one kind.
    func title(for kind: Block.Kind) -> String {
        switch (self, kind) {
        case (.bar, .outlook): "Zones bar"
        case (.bar, .pace), (.bar, .perDay), (.bar, .today): "Bar + tick"
        case (.bar, .models): "Stacked bar"
        case (.ring, .models): "Donut"
        case (.line, .today): "Day curve"
        case (.line, .spend): "Daily line"
        case (.dial, _): "Zone dial"
        default: title
        }
    }

    var title: String {
        switch self {
        case .none: "None"
        case .bar: "Bar"
        case .ring: "Ring"
        case .dial: "Zone dial"
        case .battery: "Battery"
        case .cells: "Cells"
        case .againstTime: "Against time"
        case .forecast: "Forecast"
        case .timeline: "Timeline"
        case .aheadBehind: "Ahead or behind"
        case .speedometer: "Speedometer"
        case .arrow: "Arrow"
        case .compare: "Can vs usual"
        case .daysLeft: "Days left"
        case .line: "Line"
        case .hours: "Hours"
        case .dots: "1 in 10 dots"
        case .timer: "Timer"
        case .strip: "Week strip"
        case .columns: "Columns"
        case .filling: "Filling up"
        case .heat: "Heat strip"
        case .total: "Running total"
        case .list: "Ranked list"
        case .symbol: "Symbol"
        case .light: "Traffic light"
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
        case look, count, number, word, name, days, legend, reset, answer, plan, mark, window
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

    /// Which quota limit window(s) this block targets on `surface`.
    func windowSelection(on surface: Surface) -> WindowSelection {
        guard let raw = choice(.window, on: surface), let parsed = WindowSelection(rawValue: raw) else {
            return .primary
        }
        return parsed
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
        case .used: [count("Used", "Left", up: true), windowSetting(defaultValue: .weekly), look(kind, [.bar, .ring, .battery, .cells, .againstTime, .none], .bar)]
        case .outlook: [count("Used by reset", "Spare", up: false), look(kind, [.bar, .forecast, .timeline, .dial, .none]) { $0.width == .wide ? .none : .bar }]
        case .pace: [look(kind, [.bar, .aheadBehind, .speedometer, .arrow, .none], .bar)]
        case .perDay: [look(kind, [.bar, .compare, .daysLeft, .none], .bar)]
        case .today: [look(kind, [.line, .hours, .bar, .none], .line)]
        case .spend: [look(kind, [.line, .columns, .total, .none], .line)]
        case .models: [look(kind, [.bar, .ring, .list, .none], .bar), toggle(.legend, "Legend") { $0.width == .wide }]
        case .chance: [count("Runs out", "Lasts", up: true), look(kind, [.dots, .dial, .ring, .bar, .none], .bar)]
        case .reset: [count("Time", "Countdown", up: true), windowSetting(defaultValue: .weekly), look(kind, [.timer, .strip, .bar, .none], .bar)]
        case .days: [look(kind, [.columns, .filling, .line, .none], .columns), days]
        case .pastDays: [look(kind, [.columns, .heat, .line, .none], .columns), days]
        case .gauge: [look(kind, [.symbol, .dial, .light, .dot], .symbol)]
        case .pools: [
            look(kind, [.bar, .ring, .cells], .bar),
            BlockSetting(key: .answer, title: "Shows", choices: [.init(value: "outlook", label: "Outlook"), .init(value: "used", label: "Used"), .init(value: "left", label: "Left")]) { _ in "outlook" },
            windowSetting(defaultValue: .weekly),
        ]
        case .accounts: [
            look(kind, [.ring, .bar, .battery, .numbers], .ring),
            windowSetting(defaultValue: .all, includeTightest: false),
            toggle(.plan, "Plan") { _ in true },
            toggle(.mark, "Provider mark") { _ in true },
        ]
        default: []
        }
    }

    /// In the menu bar every reading can show a small shape, its number, and its word; the old
    /// widths map onto them: compact is the number alone, regular adds the shape, wide the word.
    private static func menuBar(_ kind: Block.Kind) -> [BlockSetting] {
        let text = [toggle(.number, "Number") { _ in true }, toggle(.word, "Word") { $0.width == .wide }]
        func shape(_ looks: [Look], _ fallback: Look) -> BlockSetting {
            look(kind, [.none] + looks) { $0.width == .compact ? .none : fallback }
        }
        return switch kind {
        case .name: [BlockSetting(key: .name, title: "Name", choices: [.init(value: "short", label: "Short"), .init(value: "full", label: "Full")]) { $0.width == .compact ? "short" : "full" }]
        case .gauge: [look(kind, [.symbol, .dial, .light, .dot], .symbol)]
        case .used: [count("Used", "Left", up: true), windowSetting(defaultValue: .weekly), shape([.bar, .ring, .battery, .cells], .bar)] + text
        case .outlook: [count("Used by reset", "Spare", up: false), shape([.bar, .dial], .bar)] + text
        case .pace: [shape([.bar, .aheadBehind, .arrow], .bar)] + text
        case .perDay: [shape([.bar], .none)] + text
        case .today: [shape([.bar, .hours], .bar)] + text
        case .spend: [shape([.line, .columns], .line)] + text
        case .models: [shape([.bar, .ring], .bar)] + text
        case .chance: [count("Runs out", "Lasts", up: true), shape([.ring, .dial], .ring)] + text
        case .reset: [count("Time", "Countdown", up: true), windowSetting(defaultValue: .weekly), shape([.timer, .bar], .timer)] + text
        case .days: [shape([.columns, .filling], .columns)] + text
        case .pastDays: [shape([.columns, .heat, .line], .columns)] + text
        default: []
        }
    }

    private static func look(_ kind: Block.Kind, _ looks: [Look], _ fallback: Look) -> BlockSetting {
        look(kind, looks) { _ in fallback }
    }

    private static func look(_ kind: Block.Kind, _ looks: [Look], _ fallback: @escaping (Block) -> Look) -> BlockSetting {
        BlockSetting(key: .look, title: "Look", choices: looks.map { .init(value: $0.rawValue, label: $0.title(for: kind)) }) { fallback($0).rawValue }
    }



    private static func count(_ up: String, _ down: String, up isUp: Bool) -> BlockSetting {
        BlockSetting(key: .count, title: "Counts", choices: [.init(value: "up", label: up), .init(value: "down", label: down)]) { _ in isUp ? "up" : "down" }
    }

    private static func toggle(_ key: BlockSetting.Key, _ title: String, _ fallback: @escaping (Block) -> Bool) -> BlockSetting {
        BlockSetting(key: key, title: title, choices: [.init(value: "on", label: "On"), .init(value: "off", label: "Off")]) { fallback($0) ? "on" : "off" }
    }

    private static var days: BlockSetting { BlockSetting(key: .days, title: "Days", choices: [.init(value: "7", label: "1 week"), .init(value: "14", label: "2 weeks")]) { $0.width == .wide ? "14" : "7" } }

    private static func windowSetting(defaultValue: WindowSelection, includeTightest: Bool = true) -> BlockSetting {
        var choices: [BlockSetting.Choice] = [
            .init(value: WindowSelection.weekly.rawValue, label: "Weekly"),
            .init(value: WindowSelection.short.rawValue, label: "5-hour"),
        ]
        if includeTightest {
            choices.append(.init(value: WindowSelection.tightest.rawValue, label: "Tightest"))
        }
        choices.append(.init(value: WindowSelection.all.rawValue, label: "All limits"))
        return BlockSetting(key: .window, title: "Limit", choices: choices) { _ in defaultValue.rawValue }
    }
}
