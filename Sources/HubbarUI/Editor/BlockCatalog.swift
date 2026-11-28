import HubbarCore
import SwiftUI

/// How the editor names and explains each kind of block.
struct BlockInfo {
    let title: String
    let summary: String
    let symbol: String
    /// Whether the kind draws differently by width.
    let hasWidths: Bool

    static func of(_ kind: Block.Kind) -> BlockInfo {
        switch kind {
        case .name: BlockInfo(title: "Name", summary: "The pool's name. Compact shows its short name.", symbol: "textformat", hasWidths: true)
        case .used: BlockInfo(title: "Used", summary: "How much of the window is used now.", symbol: "chart.bar.fill", hasWidths: true)
        case .outlook: BlockInfo(title: "Outlook", summary: "If the rest goes like usual: room to spare, or when it runs out.", symbol: "binoculars", hasWidths: true)
        case .days: BlockInfo(title: "Days ahead", summary: "What each day left usually takes, with today so far.", symbol: "calendar", hasWidths: true)
        case .pools: BlockInfo(title: "All pools", summary: "Every pool as a bar: used now and where it is headed.", symbol: "square.stack.3d.up", hasWidths: false)
        case .accounts: BlockInfo(title: "Accounts", summary: "Every account with its quota windows.", symbol: "person.2", hasWidths: false)
        case .gauge: BlockInfo(title: "Gauge", summary: "A needle that shows how the outlook looks.", symbol: "gauge.with.dots.needle.33percent", hasWidths: false)
        case .pace: BlockInfo(title: "Pace", summary: "Used now against what usual days would have used by now.", symbol: "speedometer", hasWidths: true)
        case .perDay: BlockInfo(title: "Can use", summary: "How much a day can take and still use the room up by the reset.", symbol: "calendar.day.timeline.left", hasWidths: true)
        case .today: BlockInfo(title: "Today", summary: "Today's use so far against a usual day by this hour.", symbol: "sun.max", hasWidths: true)
        case .pastDays: BlockInfo(title: "Past days", summary: "What each of the last two weeks' days used.", symbol: "chart.bar.xaxis", hasWidths: true)
        case .spend: BlockInfo(title: "Spend", summary: "What this window's use would cost at list prices.", symbol: "dollarsign.circle", hasWidths: true)
        case .models: BlockInfo(title: "Models", summary: "Which models this window's use went to.", symbol: "cpu", hasWidths: true)
        case .chance: BlockInfo(title: "Run out chance", summary: "The chance the pool runs out before it resets.", symbol: "dice", hasWidths: true)
        case .reset: BlockInfo(title: "Resets", summary: "When the pool's room comes back.", symbol: "arrow.counterclockwise", hasWidths: true)
        default: BlockInfo(title: kind.rawValue, summary: "Made by a newer hubbar; kept as it is.", symbol: "questionmark.square.dashed", hasWidths: false)
        }
    }
}

extension Surface {
    var title: String {
        switch self {
        case .menuBar: "Menu bar"
        case .menu: "Menu"
        case .hover: "Hovering a pool"
        }
    }
}

extension Block.Width {
    var title: String {
        switch self {
        case .compact: "Compact"
        case .regular: "Regular"
        case .wide: "Wide"
        }
    }
}

/// What a drag carries: a block being moved, or a new block of a kind from the palette.
enum DragItem {
    case block(String)
    case kind(Block.Kind)

    init?(_ text: String) {
        if text.hasPrefix("block:") { self = .block(String(text.dropFirst(6))) }
        else if text.hasPrefix("kind:") { self = .kind(Block.Kind(rawValue: String(text.dropFirst(5)))) }
        else { return nil }
    }

    var text: String {
        switch self {
        case let .block(id): "block:\(id)"
        case let .kind(kind): "kind:\(kind.rawValue)"
        }
    }
}
