import Charts
import HubbarCore
import SwiftUI

/// What a metric's graph draws in one look. Shares run from 0 to 1; `Graph` builds the figures a
/// shape of data allows.
enum Figure: Equatable {
    /// A share as a capsule, with an optional tick for usual or for time passed.
    case bar(Double, tick: Double? = nil, color: Color = Palette.used)
    case ring(Double, color: Color = Palette.used)
    /// A share as a battery's charge: reads naturally as what is left.
    case battery(Double, color: Color = Palette.used)
    /// A share as a row of cells, filled to the nearest whole cell.
    case cells(Double, color: Color = Palette.used)
    /// A share on an arc of fine, tight, and out zones, with a needle; zones end at these shares.
    case dial(Double, zones: [Double])
    /// Shares laid end to end, each of 100.
    case segments([SegmentBar.Segment])
    /// Shares laid round a ring, each of 100.
    case donut([SegmentBar.Segment])
    /// Shares as ranked rows, each with its name.
    case list([SegmentBar.Segment])
    /// Ahead (positive) or behind (negative) of usual, from -1 to 1, out from a middle line.
    case diverging(Double, color: Color)
    /// Ahead or behind of usual, from -1 to 1, as a needle from slow to fast.
    case speedometer(Double, color: Color)
    /// Which way something heads: up, level, or down.
    case arrow(Int, color: Color)
    /// One share against another, as two bars: the first solid, the second soft.
    case pair(Double, Double, color: Color)
    /// The days left, each standing as high as it may use, against a dashed usual day.
    case allowance(days: Int, level: Double, usual: Double?, color: Color)
    case line([Double], color: Color = Palette.used)
    case columns(Series)
    /// Values as cells shaded by size, the latest last.
    case heat([Double], color: Color = Palette.used)
    /// Today's hours (solid) over a usual day's (soft), midnight to midnight.
    case hours(today: [Double], usual: [Double], color: Color)
    /// Today adding up (line) over a usual day adding up (soft area), with now marked, in hours.
    case curve(today: [Double], usual: [Double], now: Double)
    /// The window from start to reset: use so far, then where usual days take it, against the
    /// full line. `now` and `out` are shares of the window's time, `used` and `headed` percents.
    case forecast(now: Double, used: Double, headed: Double, out: Double?, color: Color)
    /// The window as a line from its start to the reset: time passed solid, the rest dashed, and
    /// where it runs out marked; in the menu, labels say when now, the end, and running out are.
    case timeline(now: Double, out: Double?, color: Color, today: Color, labels: TimelineLabels? = nil)
    /// The room filling up: used so far, then each day ahead as its own piece with its day under
    /// it, against the full bar; past the end the pieces turn to the warning color.
    case filling(used: Double, days: [Piece], color: Color)
    /// A chance as ten dots, as many lit as in ten futures.
    case dots(Double, color: Color)
    /// What is left of the window as a timer's slice.
    case timer(Double)
    /// The window's days, the passed ones filled and today standing out.
    case strip(days: Int, today: Int)
    case light(Reading.Tone)
    case dot(Color)
    case symbol(String, color: Color)
    /// The metric's own symbol, small, before its number in the menu bar.
    case icon(String, color: Color)
    case mark(Provider)
    case table([TableRow])

    /// The same figure without words, for a small preview where they would not fit.
    var withoutLabels: Figure {
        if case let .timeline(now, out, color, today, _) = self { return .timeline(now: now, out: out, color: color, today: today) }
        return self
    }

    /// Whether the graph reads well taller, so it fills the room a row gives it. A single line or
    /// ring would only look stretched, so those keep their size.
    var stretches: Bool {
        switch self {
        case .columns, .hours, .curve, .allowance, .forecast: true
        default: false
        }
    }

    /// Whether it is rows of text, which want a title when nothing else names them.
    var hasRows: Bool {
        switch self {
        case .list, .table: true
        default: false
        }
    }
}

/// How large a figure is drawn.
enum FigureSize: Equatable {
    /// In a menu, where a graph that stretches starts at `height` and grows with its row.
    case menu(height: CGFloat)
    case menuBar
    /// Inside a list row, bars at `width`.
    case row(width: CGFloat)
    /// On a line under a list row, sharing its width.
    case line

    var isSmall: Bool {
        if case .menu = self { return false }
        return true
    }

    /// The width of a figure that is `own` wide in the menu bar; nil fills what there is.
    func width(_ own: CGFloat) -> CGFloat? {
        switch self {
        case .menu, .line: nil
        case .menuBar: own
        case let .row(width): width
        }
    }

}

/// Fine, then tight, then out: the colors of a dial's zones, in order.
private let zoneColors = [Palette.used, Palette.tight, Palette.out]

/// Draws a figure at a size. `picked` is the column the pointer is on.
struct FigureView: View {
    let figure: Figure
    var size = FigureSize.menu(height: 28)
    var picked: Binding<Int?>?

    var body: some View {
        if figure.stretches, case let .menu(height) = size {
            // The names under columns come on top of the height, not out of it.
            let height = labelsColumns ? height + 18 : height
            shape.frame(minHeight: height, idealHeight: height, maxHeight: .infinity)
        } else {
            shape
        }
    }

    @ViewBuilder
    private var shape: some View {
        let small = size.isSmall
        let barWidth = size.width(24)
        switch figure {
        case let .bar(value, tick, color):
            Meter(value: value, tick: tick, color: color, height: Scale.bar).frame(width: barWidth)
        case let .ring(value, color):
            Ring(value: value, color: color, size: small ? 11 : 26, line: small ? 2 : 4)
        case let .battery(value, color):
            Battery(value: value, color: color, size: small ? CGSize(width: 22, height: 11) : CGSize(width: 40, height: 18))
        case let .cells(value, color):
            Cells(value: value, color: color, count: size == .menuBar ? 5 : 10, cell: small ? CGSize(width: 4, height: 9) : nil)
                .frame(height: small ? 9 : 10)
        case let .dial(value, zones):
            Dial(value: value, zones: zones, size: small ? 15 : 36)
        case let .segments(segments):
            SegmentBar(segments: segments, height: Scale.bar).frame(width: barWidth)
        case let .donut(segments):
            SegmentRing(segments: segments, size: small ? 11 : 26, line: small ? 2.5 : 5)
        case let .list(segments):
            RankedList(segments: segments)
        case let .diverging(gap, color):
            Diverging(gap: gap, color: color, height: Scale.bar).frame(width: barWidth)
        case let .speedometer(gap, color):
            Speedometer(gap: gap, color: color, width: small ? 20 : 52, labels: !small)
        case let .arrow(direction, color):
            Image(systemName: direction > 0 ? "arrow.up.right" : direction < 0 ? "arrow.down.right" : "arrow.right")
                .font(.system(size: small ? 11 : 20, weight: .bold))
                .foregroundStyle(color)
        case let .pair(value, other, color):
            VStack(alignment: .leading, spacing: 4) {
                Meter(value: value, color: color)
                Meter(value: other, color: Palette.soft(color))
            }
        case let .allowance(days, level, usual, color):
            Allowance(days: days, level: level, usual: usual, color: color)
        case let .line(values, color):
            Sparkline(values: values, color: color, line: small ? 1.2 : 1.5)
                .frame(width: size.width(22), height: menuHeight ?? 12)
        case let .columns(series):
            Columns(series: series, small: small, labels: labelsColumns, picked: picked)
                .frame(width: size.width(22), height: small ? 12 : nil)
        case let .heat(values, color):
            Heat(values: values, color: color, small: small)
                .frame(width: size.width(30), height: small ? 9 : 12)
        case let .hours(today, usual, color):
            Hours(today: today, usual: usual, color: color, spacing: small ? 0.5 : 1.5)
                .frame(width: size.width(30), height: small ? 12 : nil)
        case let .curve(today, usual, now):
            DayCurve(today: today, usual: usual, now: now).frame(width: size.width(30), height: small ? 12 : nil)
        case let .forecast(now, used, headed, out, color):
            Forecast(now: now, used: used, headed: headed, out: out, color: color)
        case let .timeline(now, out, color, today, labels):
            Timeline(now: now, out: out, color: color, today: today, labels: small ? nil : labels).frame(width: barWidth)
        case let .filling(used, days, color):
            Filling(used: used, days: days, color: color, labels: !small).frame(width: size.width(30))
        case let .dots(chance, color):
            Dots(chance: chance, color: color, size: small ? 3 : 7).frame(width: small ? 20 : nil)
        case let .timer(left):
            Timer(left: left, size: small ? 12 : 28)
        case let .strip(days, today):
            Strip(days: days, today: today, small: small).frame(width: size.width(30))
        case let .light(tone):
            TrafficLight(tone: tone, lamp: small ? 4 : 8)
        case let .dot(color):
            Circle().fill(color).frame(width: small ? 9 : 14, height: small ? 9 : 14)
        case let .symbol(name, color):
            Image(systemName: name).font(small ? .body : .title2).foregroundStyle(color)
        case let .icon(name, color):
            Image(systemName: name).font(.system(size: small ? 10 : 14, weight: .semibold)).foregroundStyle(color)
        case let .mark(provider):
            ProviderMark(provider: provider)
        case let .table(rows):
            TableRows(rows: rows)
        }
    }

    private var labelsColumns: Bool {
        guard case let .columns(series) = figure, let menuHeight else { return false }
        return menuHeight > 40 && !series.labels.isEmpty
    }

    private var menuHeight: CGFloat? {
        if case let .menu(height) = size { return height }
        return nil
    }
}

// MARK: Shapes

/// An arc of three quarters in fine, tight, and out zones, with a needle at the value.
struct Dial: View {
    let value: Double
    let zones: [Double]
    var size: CGFloat = 36

    var body: some View {
        let line = max(2, size / 10)
        let value = Meter.clamp(value)
        let starts = [0] + zones.dropLast()
        ZStack {
            ForEach(Array(zip(starts, zones).enumerated()), id: \.offset) { index, zone in
                Circle().trim(from: 0.75 * zone.0 + 0.004, to: 0.75 * zone.1 - 0.004)
                    .stroke(zoneColors[min(index, 2)], style: StrokeStyle(lineWidth: line))
            }
            Capsule().fill(Color.primary.opacity(0.85))
                .frame(width: size * 0.4, height: max(1.5, line * 0.6))
                .offset(x: size * 0.2)
                .rotationEffect(.degrees(270 * value))
            Circle().fill(Color.primary.opacity(0.85)).frame(width: line * 1.4, height: line * 1.4)
        }
        .rotationEffect(.degrees(135))
        .frame(width: size, height: size)
        .padding(line / 2)
        .smoothly(value: value)
        .accessibilityHidden(true)
    }
}

/// A battery whose charge is the share.
struct Battery: View {
    let value: Double
    var color: Color = Palette.used
    var size = CGSize(width: 40, height: 18)

    var body: some View {
        // The gap between case and charge matches the case's line, and the charge's corners
        // follow the case's, so the two read as one shape at any size.
        let line = max(1, size.height / 12)
        let gap = line
        let radius = size.height * 0.28
        let nub = max(1.5, size.width / 16)
        let body = CGSize(width: size.width - nub - 1, height: size.height)
        let inner = CGSize(width: body.width - 2 * (line + gap), height: body.height - 2 * (line + gap))
        HStack(spacing: 1) {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.7), lineWidth: line)
                .frame(width: body.width, height: body.height)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: max(1, radius - line - gap), style: .continuous)
                        .fill(color)
                        .frame(width: max(0, inner.width * Meter.clamp(value)), height: inner.height)
                        .padding(.leading, line + gap)
                }
            RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.7))
                .frame(width: nub, height: size.height / 2.5)
        }
        .frame(width: size.width, height: size.height)
        .smoothly(value: value)
        .accessibilityHidden(true)
    }
}

/// A row of cells, as many filled as the share covers.
struct Cells: View {
    let value: Double
    var color: Color = Palette.used
    var count = 10
    var cell: CGSize?

    var body: some View {
        // Any use at all lights a cell, so a little never reads as nothing.
        let lit = value > 0 ? max(1, Int((Meter.clamp(value) * Double(count)).rounded())) : 0
        HStack(spacing: cell == nil ? 3 : 1.5) {
            ForEach(0 ..< count, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(index < lit ? color : Palette.track)
                    .frame(width: cell?.width, height: cell?.height)
            }
        }
        .smoothly(value: lit)
        .accessibilityHidden(true)
    }
}

/// A ring made of shares laid end to end, each a share of 100.
struct SegmentRing: View {
    let segments: [SegmentBar.Segment]
    var size: CGFloat = 14
    var line: CGFloat = 2.5

    var body: some View {
        let ends = segments.reduce(into: [Double]()) { $0.append(($0.last ?? 0) + Meter.clamp($1.value / 100)) }
        ZStack {
            Circle().stroke(Palette.track, lineWidth: line)
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                Circle().trim(from: index == 0 ? 0 : min(ends[index - 1], 1), to: min(ends[index], 1))
                    .stroke(segment.color, style: StrokeStyle(lineWidth: line, lineCap: .butt))
            }
        }
        .rotationEffect(.degrees(-90))
        .frame(width: size, height: size)
        .padding(line / 2)
        .smoothly(value: segments.map(\.value))
    }
}

/// Shares as rows, largest first: the name, a bar, and the share or what it amounts to.
struct RankedList: View {
    let segments: [SegmentBar.Segment]

    var body: some View {
        let shown = segments.prefix(5)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(shown) { segment in
                HStack(spacing: Scale.gap) {
                    ColumnText(all: Set(shown.map(\.id)), alignment: .leading) { Text(verbatim: segment.id).foregroundStyle(Palette.caption) }
                    Meter(value: segment.value / 100, color: segment.color).frame(minWidth: 24)
                    ColumnText(all: Set(shown.map(\.text))) { Text(verbatim: segment.text) }.layoutPriority(1)
                }
                .help("\(segment.id): \(segment.text)")
            }
        }
        .font(Scale.small)
        .lineLimit(1)
        .monospacedDigit()
    }
}

/// Named rows with their values at the end, and a bar under a row that has a share.
struct TableRows: View {
    let rows: [TableRow]

    var body: some View {
        VStack(alignment: .leading, spacing: rows.contains { $0.share != nil } ? Scale.gap : 5) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: Scale.line) {
                    HStack(spacing: Scale.gap) {
                        if let symbol = row.symbol {
                            Image(systemName: symbol).imageScale(.small).foregroundStyle(Palette.caption)
                        }
                        Text(row.name).layoutPriority(1)
                        if let detail = row.detail {
                            Text(detail).foregroundStyle(Palette.caption)
                        }
                        Spacer(minLength: 0)
                        ForEach(Array(row.values.enumerated()), id: \.offset) { index, value in
                            ColumnText(all: Set(rows.compactMap { $0.values[safe: index] })) {
                                Text(verbatim: value).foregroundStyle(index > 0 ? Palette.caption : row.isTight ? Palette.tightText : .primary)
                            }
                            .layoutPriority(2)
                        }
                    }
                    if let share = row.share { Meter(value: share, color: row.color) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(Scale.small)
        .lineLimit(1)
        .monospacedDigit()
    }
}

/// A track with a middle line; the fill runs right when ahead and left when behind.
struct Diverging: View {
    let gap: Double
    let color: Color
    var height: CGFloat = Scale.bar

    var body: some View {
        Capsule().fill(Palette.track)
            .overlay {
                GeometryReader { geometry in
                    let half = geometry.size.width / 2
                    let length = half * min(abs(gap), 1)
                    Rectangle().fill(color).frame(width: length).offset(x: gap >= 0 ? half : half - length)
                }
                .clipShape(Capsule())
            }
            .overlay { Tick(at: 0.5) }
            .frame(height: height)
        .smoothly(value: gap)
    }
}

/// A half circle from slow on the left to fast on the right, with a needle; usual is straight up.
struct Speedometer: View {
    let gap: Double
    let color: Color
    var width: CGFloat = 52
    var labels = true

    var body: some View {
        let line = max(2, width / 14)
        let angle = Angle.degrees(90 * min(max(gap, -1), 1))
        VStack(spacing: 2) {
            // The half circle drawn whole inside its frame: the stroke and its round ends included.
            ZStack(alignment: .bottom) {
                Path { path in
                    path.addArc(center: CGPoint(x: (width + line) / 2, y: width / 2 + line / 2), radius: width / 2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                }
                .stroke(Palette.track, style: StrokeStyle(lineWidth: line, lineCap: .round))
                Capsule().fill(color)
                    .frame(width: max(1.5, line * 0.7), height: width * 0.42)
                    .rotationEffect(angle, anchor: .bottom)
                    .padding(.bottom, line / 2)
            }
            .frame(width: width + line, height: width / 2 + line)
            if labels {
                HStack {
                    Text("slow")
                    Spacer()
                    Text("fast")
                }
                .font(.system(size: 10))
                .foregroundStyle(Palette.caption)
                .frame(width: width + 12)
            }
        }
        .smoothly(value: gap)
        .accessibilityHidden(true)
    }
}

/// One column per day left, each the room that day may use, filled as far as a usual day goes;
/// a usual day that needs more than the room fills it in the warning color.
struct Allowance: View {
    let days: Int
    let level: Double
    let usual: Double?
    let color: Color

    var body: some View {
        let share = usual.map { $0 / max(level, .leastNonzeroMagnitude) } ?? 0
        GeometryReader { geometry in
            let height = geometry.size.height
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0 ..< max(1, min(days, 14)), id: \.self) { _ in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(Palette.track)
                        RoundedRectangle(cornerRadius: 2).fill(share > 1 ? Palette.out : color)
                            .frame(height: share > 0 ? max(2, height * Meter.clamp(share)) : 0)
                    }
                }
            }
        }
        .smoothly(value: [level, usual ?? -1])
        .accessibilityHidden(true)
    }
}

/// One rounded column per value, the latest in full color and the rest soft, with an optional
/// dashed average. For days ahead every column is soft, over what today has used already.
struct Columns: View {
    let series: Series
    var small = false
    /// Whether each column's name stands under it.
    var labels = false
    var picked: Binding<Int?>?

    var body: some View {
        let (values, done) = (series.values, series.done ?? 0)
        let average = small ? nil : series.average
        let top = max(values.max() ?? 0, (values.first ?? 0) + done, average ?? 0, .leastNonzeroMagnitude)
        let spacing: CGFloat = small ? 1 : 3
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let gap = seriesGap(width: geometry.size.width, count: values.count, small: small)
                let height = { (value: Double) in geometry.size.height * value / top }
                ZStack(alignment: .bottomLeading) {
                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                            let full = index == picked?.wrappedValue || series.done == nil && index == values.count - 1
                            VStack(spacing: 0) {
                                Rectangle().fill(full ? series.color : Palette.soft(series.color)).frame(height: max(1, height(value)))
                                if index == 0, done > 0 { Rectangle().fill(series.color).frame(height: height(done)) }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: min(2, gap)))
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    if let average {
                        Path { path in
                            let y = geometry.size.height - height(average)
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                        }
                        .stroke(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard let picked, !series.points.isEmpty else { return }
                    if case let .active(point) = phase {
                        picked.wrappedValue = min(max(Int(point.x / geometry.size.width * CGFloat(values.count)), 0), values.count - 1)
                    } else {
                        picked.wrappedValue = nil
                    }
                }
            }
            if labels {
                HStack(spacing: spacing) {
                    ForEach(Array(series.labels.enumerated()), id: \.offset) { _, label in
                        Text(verbatim: values.count > 7 ? String(label.prefix(1)) : label).frame(maxWidth: .infinity)
                    }
                }
                .font(Scale.small)
                .foregroundStyle(Palette.caption)
                .lineLimit(1)
            }
        }
        .smoothly(value: values)
        .accessibilityHidden(true)
    }
}

/// Today from midnight to midnight: the soft area is a usual day adding up, the line is today,
/// and the dashed mark is now.
struct DayCurve: View {
    let today: [Double]
    let usual: [Double]
    let now: Double

    var body: some View {
        Chart {
            ForEach(Self.running(usual), id: \.hour) { point in
                AreaMark(x: .value("Hour", point.hour), y: .value("Usual", point.total))
                    .foregroundStyle(LinearGradient(colors: [Palette.used.opacity(0.30), Palette.used.opacity(0.06)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
            }
            ForEach(Self.running(today, until: now), id: \.hour) { point in
                LineMark(x: .value("Hour", point.hour), y: .value("Today", point.total))
                    .foregroundStyle(Palette.used)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            RuleMark(x: .value("Now", now))
                .foregroundStyle(Color.primary.opacity(0.3))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
        }
        .chartXScale(domain: 0 ... 24)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .smoothly(value: today)
        .accessibilityHidden(true)
    }

    /// The hours added up, starting from zero at midnight. The hour under way ends at `now`, so
    /// today never runs ahead of the clock.
    static func running(_ hours: [Double], until now: Double = 24) -> [(hour: Double, total: Double)] {
        var total = 0.0
        return [(0, 0)] + hours.enumerated().map { index, value in
            total += value
            return (min(Double(index + 1), max(now, Double(index))), total)
        }
    }
}

/// Long machine histories can fill a whole tile with gaps alone. Reserve at least
/// two thirds of each sample's share of the available width for its mark.
private func seriesGap(width: CGFloat, count: Int, small: Bool) -> CGFloat {
    min(small ? 1 : 3, width / CGFloat(max(1, count)) / 3)
}

/// Values as cells, darker the bigger, the latest last.
struct Heat: View {
    let values: [Double]
    var color: Color = Palette.used
    var small = false

    var body: some View {
        let top = max(values.max() ?? 0, .leastNonzeroMagnitude)
        GeometryReader { geometry in
            let gap = seriesGap(width: geometry.size.width, count: values.count, small: small)
            HStack(spacing: gap) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                    RoundedRectangle(cornerRadius: min(2, gap * 2))
                        .fill(color.opacity(0.12 + 0.88 * value / top))
                }
            }
        }
        .smoothly(value: values)
        .accessibilityHidden(true)
    }
}

/// A usual day's hours as soft columns, with today's so far solid in front.
struct Hours: View {
    let today: [Double]
    let usual: [Double]
    let color: Color
    var spacing: CGFloat = 1.5

    var body: some View {
        let top = max((today + usual).max() ?? 0, .leastNonzeroMagnitude)
        GeometryReader { geometry in
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(0 ..< 24, id: \.self) { hour in
                    ZStack(alignment: .bottom) {
                        // Every hour keeps a sliver, so quiet night hours still mark the axis.
                        RoundedRectangle(cornerRadius: 1).fill(Palette.track).frame(height: 2)
                        RoundedRectangle(cornerRadius: 1).fill(Palette.soft(color))
                            .frame(height: geometry.size.height * (usual[safe: hour] ?? 0) / top)
                        RoundedRectangle(cornerRadius: 1).fill(color)
                            .frame(height: geometry.size.height * (today[safe: hour] ?? 0) / top)
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .smoothly(value: today)
        .accessibilityHidden(true)
    }
}

/// The window's use over time: solid up to now, dashed where usual days take it, against the
/// dashed full line; past running out the line turns to the warning color.
struct Forecast: View {
    let now: Double
    let used: Double
    let headed: Double
    let out: Double?
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let top = max(100, min(headed, 100)) * 1.08
            let point = { (x: Double, y: Double) in CGPoint(x: size.width * Meter.clamp(x), y: size.height * (1 - min(y, 100) / top)) }
            let end = out.map { (x: $0, y: 100.0) } ?? (x: 1, y: headed)
            ZStack {
                Path { path in
                    path.move(to: point(0, 100))
                    path.addLine(to: point(1, 100))
                }
                .stroke(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                Path { path in
                    path.move(to: point(0, 0))
                    path.addLine(to: point(now, used))
                }
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                Path { path in
                    path.move(to: point(now, used))
                    path.addLine(to: point(end.x, end.y))
                }
                .stroke(color.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 3]))
                if let out {
                    Path { path in
                        path.move(to: point(out, 100))
                        path.addLine(to: point(1, 100))
                    }
                    .stroke(Palette.out, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
                Circle().fill(color).frame(width: 5, height: 5).position(point(now, used))
            }
        }
        .smoothly(value: [now, used, headed, out ?? -1])
        .accessibilityHidden(true)
    }
}

/// What a timeline says under its marks.
struct TimelineLabels: Equatable {
    /// At the end: "resets Fri", with what is left then when it lasts: "38% spare".
    var end: String
    var outcome: String?
    /// At the mark where it runs out: "runs out Tue 14:00".
    var out: String?
}

/// One day ahead in a filling bar: its share of the pool and its short name.
struct Piece: Equatable {
    var label: String
    var value: Double
}

/// The window from start to reset: the time passed solid, the rest dashed, a dot for now, and a
/// flag at the end; running out turns the line red from that point on.
struct Timeline: View {
    let now: Double
    let out: Double?
    /// How the whole window goes.
    let color: Color
    /// How it stands this moment: a short limit can hold back a budget that lasts.
    let today: Color
    var labels: TimelineLabels?

    var body: some View {
        let mark: CGFloat = labels == nil ? 6 : 9
        VStack(alignment: .leading, spacing: 4) {
            // Running out is named above its mark, so it never crowds the labels at either end.
            if let label = labels?.out, let out {
                GeometryReader { geometry in
                    Text(verbatim: label)
                        .font(Scale.small)
                        .foregroundStyle(Palette.out)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: geometry.size.width, alignment: .leading)
                        .alignmentGuide(.leading) { text in text[.leading] }
                        .offset(x: Self.labelOffset(at: out, width: geometry.size.width))
                }
                .frame(height: 14)
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                let x = { (share: Double) in width * Meter.clamp(share) }
                let middle = geometry.size.height / 2
                ZStack(alignment: .topLeading) {
                    Path { path in
                        path.move(to: CGPoint(x: x(now), y: middle))
                        path.addLine(to: CGPoint(x: x(out ?? 1), y: middle))
                    }
                    .stroke(color.opacity(0.5), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 3]))
                    Capsule().fill(color).frame(width: x(now), height: 3).offset(y: middle - 1.5)
                    if let out {
                        Capsule().fill(Palette.out).frame(width: max(3, x(1) - x(out)), height: 3).offset(x: x(out), y: middle - 1.5)
                        Capsule().fill(Palette.out).frame(width: 2, height: geometry.size.height).offset(x: x(out) - 1)
                    }
                    Circle().fill(today).frame(width: mark, height: mark).offset(x: x(now) - mark / 2, y: middle - mark / 2)
                    // The reset: a filled end when the pool lasts, an empty one when it runs dry.
                    Circle().strokeBorder(out == nil ? color : Palette.out, lineWidth: 2)
                        .background(Circle().fill(out == nil ? color.opacity(0.35) : .clear))
                        .frame(width: mark, height: mark)
                        .offset(x: width - mark, y: middle - mark / 2)
                }
            }
            .frame(height: labels == nil ? 8 : 12)
            if let labels {
                UnderMark(share: now) {
                    Text("now")
                    HStack(spacing: 6) {
                        Text(verbatim: labels.end)
                        if let outcome = labels.outcome {
                            Text(verbatim: outcome).foregroundStyle(color)
                        }
                    }
                }
                .font(Scale.small)
                .foregroundStyle(Palette.caption)
                .lineLimit(1)
            }
        }
        .smoothly(value: [now, out ?? -1])
        .accessibilityHidden(true)
    }

    /// Its first label centered under a share of the width, its second at the end. Near either end the
    /// first moves over just enough to stay whole and apart from the second.
    struct UnderMark: SwiftUI.Layout {
        let share: Double
        static let gap: CGFloat = 8

        static func start(share: Double, label: CGFloat, end: CGFloat, width: CGFloat) -> CGFloat {
            max(0, min(width * min(max(share, 0), 1) - label / 2, width - end - gap - label))
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache _: inout ()) -> CGSize {
            let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
            let least = sizes.reduce(Self.gap) { $0 + $1.width }
            return CGSize(width: max(least, proposal.replacingUnspecifiedDimensions(by: CGSize(width: least, height: 0)).width), height: sizes.map(\.height).max() ?? 0)
        }

        func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: LayoutSubviews, cache _: inout ()) {
            guard subviews.count == 2 else { return }
            let label = subviews[0].sizeThatFits(.unspecified).width, end = subviews[1].sizeThatFits(.unspecified).width
            subviews[0].place(at: CGPoint(x: bounds.minX + Self.start(share: share, label: label, end: end, width: bounds.width), y: bounds.minY), proposal: .unspecified)
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: .unspecified)
        }
    }

    /// Where the running out label starts: centered on its mark, kept inside the line, assuming
    /// a label of about 100 points.
    static func labelOffset(at share: Double, width: CGFloat) -> CGFloat {
        let label: CGFloat = 100
        return min(max(0, width * Meter.clamp(share) - label / 2), max(0, width - label))
    }
}

/// The pool as a bar that fills up: what is used solid, then each day ahead as its own piece with
/// a small gap between, and the room left empty at the end. Pieces past the end are cut off
/// there and the bar turns to the warning color.
struct Filling: View {
    let used: Double
    let days: [Piece]
    let color: Color
    var labels = true

    var body: some View {
        let height: CGFloat = labels ? 8 : 5
        let gap: CGFloat = labels ? 2 : 1
        let overflows = used + days.reduce(0) { $0 + $1.value } > 100
        let tint = overflows ? Palette.out : color
        let pieces = Self.clip([Piece(label: "", value: used)] + days)
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geometry in
                let width = geometry.size.width - gap * CGFloat(max(0, pieces.count - 1))
                HStack(spacing: gap) {
                    ForEach(Array(pieces.enumerated()), id: \.offset) { index, piece in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(index == 0 ? tint : Palette.soft(tint))
                            .frame(width: max(0, width * piece.value / 100))
                    }
                    Spacer(minLength: 0)
                }
                .background(RoundedRectangle(cornerRadius: 2).fill(Palette.track))
            }
            .frame(height: height)
            if labels {
                GeometryReader { geometry in
                    let width = geometry.size.width - gap * CGFloat(max(0, pieces.count - 1))
                    HStack(spacing: gap) {
                        ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                            // A day too narrow for its name stays unnamed rather than crowding.
                            Text(verbatim: width * piece.value / 100 >= 14 ? piece.label : "")
                                .frame(width: max(0, width * piece.value / 100), alignment: .center)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(Palette.caption)
                .frame(height: 12)
            }
        }
        .smoothly(value: pieces.map(\.value))
        .accessibilityHidden(true)
    }

    /// The pieces, cut off where they reach 100.
    static func clip(_ pieces: [Piece]) -> [Piece] {
        var total = 0.0
        return pieces.compactMap { piece in
            let value = min(piece.value, max(0, 100 - total))
            total += piece.value
            return value > 0 || piece.label.isEmpty ? Piece(label: piece.label, value: value) : nil
        }
    }
}

/// Ten dots in two rows, as many lit as the chance covers in ten futures.
struct Dots: View {
    let chance: Double
    let color: Color
    var size: CGFloat = 7

    var body: some View {
        let lit = Int((Meter.clamp(chance) * 10).rounded())
        VStack(alignment: .leading, spacing: size * 0.5) {
            ForEach(0 ..< 2, id: \.self) { row in
                HStack(spacing: size * 0.5) {
                    ForEach(0 ..< 5, id: \.self) { column in
                        Circle().fill(row * 5 + column >= 10 - lit ? color : Palette.track)
                            .frame(width: size, height: size)
                    }
                }
            }
        }
        .smoothly(value: lit)
        .accessibilityHidden(true)
    }
}

/// A timer's face: the slice still to go, running down clockwise from the top.
struct Timer: View {
    let left: Double
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            Circle().fill(Palette.track)
            PieSlice(share: Meter.clamp(left)).fill(Color.secondary.opacity(0.75))
            Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: max(1, size / 18))
        }
        .frame(width: size, height: size)
        .smoothly(value: left)
        .accessibilityHidden(true)
    }
}

private struct PieSlice: Shape {
    var share: Double
    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: center)
        path.addArc(center: center, radius: rect.width / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * share), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// The window's days as cells: passed ones filled, today taller, the rest empty.
struct Strip: View {
    let days: Int
    let today: Int
    var small = false

    var body: some View {
        HStack(alignment: .center, spacing: small ? 1 : 3) {
            ForEach(0 ..< max(days, 1), id: \.self) { day in
                RoundedRectangle(cornerRadius: small ? 1 : 2)
                    .fill(day < today ? Color.secondary.opacity(0.6) : day == today ? Color.primary.opacity(0.85) : Palette.track)
                    .frame(height: day == today ? (small ? 11 : 16) : (small ? 7 : 10))
            }
        }
        .frame(height: small ? 11 : 16)
        .accessibilityHidden(true)
    }
}

/// Three lamps, the one lit that says how things look.
struct TrafficLight: View {
    let tone: Reading.Tone
    var lamp: CGFloat = 8

    var body: some View {
        let lit = tone == .out ? 0 : tone == .tight ? 1 : tone == .plain ? 2 : -1
        VStack(spacing: lamp * 0.35) {
            ForEach(0 ..< 3, id: \.self) { index in
                Circle().fill(index == lit ? [Palette.out, Palette.tight, Palette.used][index] : Palette.track)
                    .frame(width: lamp, height: lamp)
            }
        }
        .padding(lamp * 0.3)
        .background(Capsule().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
