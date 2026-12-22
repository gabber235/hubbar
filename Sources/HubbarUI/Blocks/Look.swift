import HubbarCore
import SwiftUI

/// The ways a metric can be drawn. Which ones it offers follows from the shapes of its data.
enum Look: String, CaseIterable {
    case none, icon, bar, headed, ring, dial, battery, cells, againstTime, forecast, timeline, aheadBehind, speedometer, arrow
    case compare, daysLeft, line, hours, dots, timer, strip, columns, filling, heat, total, list, table, symbol, light, dot

    var title: String {
        switch self {
        case .none: "None"
        case .icon: "Icon"
        case .bar: "Bar"
        case .headed: "Bar + forecast"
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
        case .compare: "Against usual"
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
        case .table: "Table"
        case .symbol: "Symbol"
        case .light: "Traffic light"
        case .dot: "Dot"
        }
    }

    /// Whether it still reads at the size of the menu bar.
    var fitsMenuBar: Bool {
        ![.forecast, .compare, .daysLeft, .list, .table].contains(self)
    }
}

/// What a metric's data is, whatever it is about. A metric says which shapes it has; each shape
/// brings the looks that can draw it.
enum DataShape: CaseIterable {
    /// A part of a limit.
    case share
    /// A part of a limit, with how much of its time has passed.
    case shareOfTime
    /// A part of a limit, and where usual days take it before it resets.
    case shareHeaded
    /// Used now, and where it is headed.
    case zones
    /// The way from now to the end of a window.
    case course
    /// How things look, in one of a few states.
    case status
    /// A value against its usual.
    case usual
    /// How far ahead of or behind usual.
    case gap
    /// What each day left may take.
    case allowance
    /// How likely something is.
    case chance
    /// Values over time.
    case series
    /// Amounts over time, which also add up.
    case amounts
    /// Parts of a whole.
    case parts
    /// A day by the hour, against a usual one.
    case day
    /// Room that fills up day by day.
    case filling
    /// How far a stretch of time has come.
    case time
    /// Named rows.
    case table
    /// A maker's mark.
    case mark

    var looks: [Look] {
        switch self {
        case .share: [.bar, .ring, .battery, .cells]
        case .shareOfTime: [.againstTime]
        case .shareHeaded: [.headed]
        case .zones: [.bar, .ring, .cells, .dial]
        case .course: [.forecast, .timeline]
        case .status: [.symbol, .light, .dot]
        case .usual: [.bar, .compare]
        case .gap: [.aheadBehind, .speedometer, .arrow]
        case .allowance: [.daysLeft]
        case .chance: [.dots, .dial, .ring, .bar]
        case .series: [.line, .columns, .heat]
        case .amounts: [.line, .columns, .heat, .total]
        case .parts: [.bar, .ring, .list]
        case .day: [.line, .hours]
        case .filling: [.filling]
        case .time: [.timer, .strip, .bar]
        case .table: [.table]
        case .mark: [.symbol]
        }
    }

    /// The look's name; a few read better named for what they show in this shape.
    func title(_ look: Look) -> String {
        switch (self, look) {
        case (.zones, .bar): "Zones bar"
        case (.usual, .bar): "Bar + tick"
        case (.parts, .bar): "Stacked bar"
        case (.parts, .ring): "Donut"
        case (.day, .line): "Day curve"
        case (.amounts, .line): "Daily line"
        default: look.title
        }
    }
}

/// A metric's data ready to draw: a figure for each look its shapes offer and the data allows.
struct Graph: Equatable {
    private(set) var figures: [Look: Figure] = [:]

    subscript(look: Look) -> Figure? { figures[look] }

    static func + (one: Graph, other: Graph) -> Graph {
        Graph(figures: one.figures.merging(other.figures) { first, _ in first })
    }

    static func share(_ value: Double, color: Color = Palette.used) -> Graph {
        Graph(figures: [.bar: .bar(value, color: color), .ring: .ring(value, color: color), .battery: .battery(value, color: color), .cells: .cells(value, color: color)])
    }

    static func shareOfTime(_ value: Double, passed: Double?, color: Color) -> Graph {
        Graph(figures: [.againstTime: .bar(value, tick: passed, color: color)])
    }

    /// A limit used this far (solid) and headed there (soft), in percent. The soft part warns by
    /// itself, so a limit with room now that runs out later shows both.
    static func shareHeaded(used: Double, headed: Double, color: Color, warning: Color) -> Graph {
        Graph(figures: [.headed: .segments([
            .init(id: "used", value: used, color: color),
            .init(id: "usual", value: max(0, min(headed, 100) - used), color: Palette.soft(warning)),
        ])])
    }

    /// `used` and `headed` in percent.
    static func zones(used: Double, headed: Double, tone: Reading.Tone) -> Graph {
        let segments = zoneSegments(used: used, headed: headed, tone: tone)
        return Graph(figures: [.bar: .segments(segments), .ring: .donut(segments), .cells: .cells(used / 100, color: tone.fill), .dial: .dial(headed / 100, zones: [0.85, 0.98, 1])])
    }

    /// Used now (solid) and what usual days add before the reset (soft).
    static func zoneSegments(used: Double, headed: Double, tone: Reading.Tone) -> [SegmentBar.Segment] {
        [
            .init(id: "used", value: used, color: tone.fill),
            .init(id: "usual", value: max(0, min(headed, 100) - used), color: Palette.soft(tone.fill)),
        ]
    }

    static func course(now: Double, used: Double, headed: Double, out: Double?, labels: TimelineLabels, color: Color, today: Color) -> Graph {
        Graph(figures: [
            .forecast: .forecast(now: now, used: used, headed: headed, out: out, color: color),
            .timeline: .timeline(now: now, out: out, color: color, today: today, labels: labels),
        ])
    }

    static func status(_ tone: Reading.Tone, symbol: String) -> Graph {
        Graph(figures: [.symbol: .symbol(symbol, color: tone.fill), .light: .light(tone), .dot: .dot(tone.fill)])
    }

    /// Both as a share of the graph's full width.
    static func usual(_ value: Double, usual: Double?, color: Color) -> Graph {
        Graph(figures: [.bar: .bar(value, tick: usual, color: color), .compare: .pair(value, usual ?? 0, color: color)])
    }

    /// `points` ahead of usual; ten either way fill the scale.
    static func gap(_ points: Double, color: Color) -> Graph {
        Graph(figures: [
            .aheadBehind: .diverging(points / 10, color: color),
            .speedometer: .speedometer(points / 10, color: color),
            .arrow: .arrow(abs(points) < 1 ? 0 : points > 0 ? 1 : -1, color: color),
        ])
    }

    static func allowance(days: Int, level: Double, usual: Double?, color: Color) -> Graph {
        Graph(figures: [.daysLeft: .allowance(days: days, level: level, usual: usual, color: color)])
    }

    /// `shown` is the chance as it is counted; the dial always shows the risk, so its zones keep
    /// their meaning.
    static func chance(_ shown: Double, risk: Double, color: Color) -> Graph {
        Graph(figures: [.dots: .dots(shown, color: color), .ring: .ring(shown, color: color), .bar: .bar(shown, color: color), .dial: .dial(risk, zones: [0.2, 0.5, 1])])
    }

    static func series(_ series: Series) -> Graph {
        Graph(figures: [.line: .line(series.values, color: series.color), .columns: .columns(series), .heat: .heat(series.values, color: series.color)])
    }

    static func amounts(_ series: Series) -> Graph {
        let total = series.values.reduce(into: [Double]()) { $0.append(($0.last ?? 0) + $1) }
        return .series(series) + Graph(figures: [.total: .line(total, color: series.color)])
    }

    static func parts(_ parts: [SegmentBar.Segment]) -> Graph {
        Graph(figures: [.bar: .segments(parts), .ring: .donut(parts), .list: .list(parts)])
    }

    static func day(today: [Double], usual: [Double], now: Double, color: Color) -> Graph {
        Graph(figures: [.line: .curve(today: today, usual: usual, now: now), .hours: .hours(today: today, usual: usual, color: color)])
    }

    static func filling(used: Double, days: [Piece], color: Color) -> Graph {
        Graph(figures: [.filling: .filling(used: used, days: days, color: color)])
    }

    static func time(passed: Double, days: Int, down: Bool) -> Graph {
        Graph(figures: [
            .timer: .timer(1 - passed),
            .strip: .strip(days: days, today: min(days - 1, Int(passed * Double(days)))),
            .bar: .bar(down ? 1 - passed : passed, color: Color.secondary.opacity(0.6)),
        ])
    }

    static func table(_ rows: [TableRow]) -> Graph { Graph(figures: [.table: .table(rows)]) }
    static func mark(_ provider: Provider) -> Graph { Graph(figures: [.symbol: .mark(provider)]) }
}

/// Values over time, the latest last unless `done` says otherwise.
struct Series: Equatable {
    var values: [Double]
    var color: Color = Palette.used
    var average: Double?
    /// For days ahead: how much of the first value has happened already, drawn solid under it.
    var done: Double?
    /// A short name under each value, where there is room.
    var labels: [String] = []
    /// What pointing at each value reads: its name and its amount.
    var points: [Point] = []

    struct Point: Equatable {
        var title: String
        var value: String
    }
}

/// One row of a table.
struct TableRow: Equatable {
    var symbol: String?
    var name: String
    var detail: String?
    var values: [String]
    /// Whether the first value stands out.
    var isTight = false
    /// A share drawn as a bar under the row.
    var share: Double?
    var color: Color = Palette.used
}
