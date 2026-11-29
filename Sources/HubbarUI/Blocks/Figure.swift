import HubbarCore
import SwiftUI

/// What a block's graph draws, already in the shape its look asks for. Shares run from 0 to 1;
/// a block builds the figure for its look from its data (`BlockView.figure`).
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
    case columns([Double], color: Color = Palette.used, average: Double? = nil)
    /// Values as cells shaded by size, the latest last.
    case heat([Double], color: Color = Palette.used)
    /// Today's hours (solid) over a usual day's (soft), midnight to midnight.
    case hours(today: [Double], usual: [Double], color: Color)
    /// The window from start to reset: use so far, then where usual days take it, against the
    /// full line. `now` and `out` are shares of the window's time, `used` and `headed` percents.
    case forecast(now: Double, used: Double, headed: Double, out: Double?, color: Color)
    /// The window as a line from now to the reset, marked where it runs out.
    case timeline(now: Double, out: Double?, color: Color)
    /// A chance as ten dots, as many lit as in ten futures.
    case dots(Double, color: Color)
    /// What is left of the window as a timer's slice.
    case timer(Double)
    /// The window's days, the passed ones filled and today standing out.
    case strip(days: Int, today: Int)
    case light(Reading.Tone)
    case dot(Color)
    case symbol(String, color: Color)

    /// Whether the graph reads well taller, so it fills the room a row gives it. A single line or
    /// ring would only look stretched, so those keep their size.
    var stretches: Bool {
        switch self {
        case .columns, .hours, .allowance, .forecast: true
        default: false
        }
    }
}

/// Fine, then tight, then out: the colors of a dial's zones, in order.
private let zoneColors = [Palette.used, Palette.tight, Palette.out]

/// Draws a figure at menu size, or at menu bar size when `small`. In the menu a graph that
/// stretches starts at `height` and grows with its row.
struct FigureView: View {
    let figure: Figure
    var small = false
    var height: CGFloat = 28

    var body: some View {
        if figure.stretches, !small {
            shape.frame(minHeight: height, idealHeight: height, maxHeight: .infinity)
        } else {
            shape
        }
    }

    @ViewBuilder
    private var shape: some View {
        let barWidth: CGFloat? = small ? 24 : nil
        switch figure {
        case let .bar(value, tick, color):
            Meter(value: value, tick: tick, color: color, height: small ? 5 : 6).frame(width: barWidth)
        case let .ring(value, color):
            Ring(value: value, color: color, size: small ? 11 : 26, line: small ? 2 : 4)
        case let .battery(value, color):
            Battery(value: value, color: color, size: small ? CGSize(width: 22, height: 11) : CGSize(width: 40, height: 18))
        case let .cells(value, color):
            Cells(value: value, color: color, count: small ? 5 : 10, cell: small ? CGSize(width: 4, height: 9) : nil)
                .frame(width: small ? 28 : nil, height: small ? 9 : 10)
        case let .dial(value, zones):
            Dial(value: value, zones: zones, size: small ? 15 : 36)
        case let .segments(segments):
            SegmentBar(segments: segments, height: small ? 5 : 6).frame(width: barWidth)
        case let .donut(segments):
            SegmentRing(segments: segments, size: small ? 11 : 26, line: small ? 2.5 : 5)
        case let .list(segments):
            RankedList(segments: segments)
        case let .diverging(gap, color):
            Diverging(gap: gap, color: color, height: small ? 5 : 6).frame(width: barWidth)
        case let .speedometer(gap, color):
            Speedometer(gap: gap, color: color, width: small ? 20 : 52, labels: !small)
        case let .arrow(direction, color):
            Image(systemName: direction > 0 ? "arrow.up.right" : direction < 0 ? "arrow.down.right" : "arrow.right")
                .font(.system(size: small ? 11 : 20, weight: .bold))
                .foregroundStyle(color)
        case let .pair(value, other, color):
            VStack(alignment: .leading, spacing: 4) {
                Meter(value: value, color: color, height: 6)
                Meter(value: other, color: color.opacity(0.35), height: 6)
            }
        case let .allowance(days, level, usual, color):
            Allowance(days: days, level: level, usual: usual, color: color)
        case let .line(values, color):
            Sparkline(values: values, color: color, line: small ? 1.2 : 1.5)
                .frame(width: small ? 22 : nil, height: small ? 12 : height)
        case let .columns(values, color, average):
            Columns(values: values, color: color, spacing: small ? 1 : 3, average: small ? nil : average)
                .frame(width: small ? 22 : nil, height: small ? 12 : nil)
        case let .heat(values, color):
            Heat(values: values, color: color, cell: small ? 4 : nil)
                .frame(width: small ? CGFloat(values.count) * 5 : nil, height: small ? 9 : 12)
        case let .hours(today, usual, color):
            Hours(today: today, usual: usual, color: color, spacing: small ? 0.5 : 1.5)
                .frame(width: small ? 30 : nil, height: small ? 12 : nil)
        case let .forecast(now, used, headed, out, color):
            Forecast(now: now, used: used, headed: headed, out: out, color: color)
        case let .timeline(now, out, color):
            Timeline(now: now, out: out, color: color).frame(width: barWidth, height: small ? 8 : 12)
        case let .dots(chance, color):
            Dots(chance: chance, color: color, size: small ? 3 : 7).frame(width: small ? 20 : nil)
        case let .timer(left):
            Timer(left: left, size: small ? 12 : 28)
        case let .strip(days, today):
            Strip(days: days, today: today, small: small).frame(width: small ? 30 : nil)
        case let .light(tone):
            TrafficLight(tone: tone, lamp: small ? 4 : 8)
        case let .dot(color):
            Circle().fill(color).frame(width: small ? 9 : 14, height: small ? 9 : 14)
        case let .symbol(name, color):
            Image(systemName: name).font(small ? .body : .title2).foregroundStyle(color)
        }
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
        let inset = max(1.5, size.height / 8)
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: size.height / 4).strokeBorder(Color.secondary.opacity(0.7), lineWidth: max(1, size.height / 12))
                GeometryReader { geometry in
                    RoundedRectangle(cornerRadius: size.height / 6)
                        .fill(color)
                        .frame(width: max(0, (geometry.size.width) * Meter.clamp(value)))
                }
                .padding(inset)
            }
            RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.7))
                .frame(width: max(1.5, size.width / 16), height: size.height / 2.5)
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

/// Shares as rows, largest first: the name, a bar, and the share.
struct RankedList: View {
    let segments: [SegmentBar.Segment]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(segments.prefix(4)) { segment in
                HStack(spacing: 6) {
                    Text(verbatim: segment.id).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                    Meter(value: segment.value / 100, color: segment.color, height: 5)
                    Text(verbatim: segment.value.percent).frame(width: 30, alignment: .trailing)
                }
            }
        }
        .font(.caption2)
        .lineLimit(1)
        .monospacedDigit()
    }
}

/// A track with a middle line; the fill runs right when ahead and left when behind.
struct Diverging: View {
    let gap: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            let half = geometry.size.width / 2
            let length = half * min(abs(gap), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Rectangle().fill(color)
                    .frame(width: length)
                    .offset(x: gap >= 0 ? half : half - length)
                Capsule().fill(Color.primary.opacity(0.75))
                    .frame(width: 2, height: height + 6)
                    .offset(x: half - 1)
            }
        }
        .frame(height: height)
        .padding(.vertical, 3)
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
            ZStack(alignment: .bottom) {
                Circle().trim(from: 0.5, to: 1)
                    .stroke(Palette.track, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .frame(width: width, height: width)
                    .offset(y: width / 2)
                Capsule().fill(color)
                    .frame(width: max(1.5, line * 0.7), height: width * 0.42)
                    .rotationEffect(angle, anchor: .bottom)
            }
            .frame(width: width + line, height: width / 2 + line / 2, alignment: .bottom)
            .clipped()
            if labels {
                HStack {
                    Text("slow")
                    Spacer()
                    Text("fast")
                }
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .frame(width: width + 8)
            }
        }
        .smoothly(value: gap)
        .accessibilityHidden(true)
    }
}

/// The days left as equal columns of what each may use, with a dashed usual day across.
struct Allowance: View {
    let days: Int
    let level: Double
    let usual: Double?
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            ZStack(alignment: .bottomLeading) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(0 ..< max(1, min(days, 14)), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.8))
                            .frame(height: max(1, height * Meter.clamp(level)))
                    }
                }
                if let usual {
                    Path { path in
                        let y = height * (1 - Meter.clamp(usual))
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                    }
                    .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
            }
        }
        .smoothly(value: [level, usual ?? -1])
        .accessibilityHidden(true)
    }
}

/// One rounded column per value, the latest in full color and the rest soft, with an optional
/// dashed average.
struct Columns: View {
    let values: [Double]
    var color: Color = Palette.used
    var spacing: CGFloat = 3
    var average: Double?

    var body: some View {
        let top = max(values.max() ?? 0, average ?? 0, .leastNonzeroMagnitude)
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                        RoundedRectangle(cornerRadius: min(2, spacing))
                            .fill(index == values.count - 1 ? color : color.opacity(0.35))
                            .frame(height: max(1, geometry.size.height * value / top))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                if let average {
                    Path { path in
                        let y = geometry.size.height * (1 - average / top)
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                    }
                    .stroke(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
            }
        }
        .smoothly(value: values)
        .accessibilityHidden(true)
    }
}

/// Values as cells, darker the bigger, the latest last.
struct Heat: View {
    let values: [Double]
    var color: Color = Palette.used
    var cell: CGFloat?

    var body: some View {
        let top = max(values.max() ?? 0, .leastNonzeroMagnitude)
        HStack(spacing: cell == nil ? 3 : 1) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(0.12 + 0.88 * value / top))
                    .frame(width: cell)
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
                        RoundedRectangle(cornerRadius: 1).fill(color.opacity(0.25))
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

/// The window as a line: a dot for now, a dot for the reset, and a mark where it runs out.
struct Timeline: View {
    let now: Double
    let out: Double?
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let middle = geometry.size.height / 2
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track).frame(height: 3)
                Capsule().fill(color.opacity(0.6)).frame(width: width * Meter.clamp(now), height: 3)
                if let out {
                    Capsule().fill(Palette.out).frame(width: max(2, width * (1 - Meter.clamp(out))), height: 3)
                        .offset(x: width * Meter.clamp(out))
                    Capsule().fill(Palette.out).frame(width: 2, height: geometry.size.height)
                        .offset(x: width * Meter.clamp(out) - 1)
                }
                Circle().fill(color).frame(width: middle * 1.3, height: middle * 1.3)
                    .offset(x: width * Meter.clamp(now) - middle * 0.65)
                Circle().fill(Color.secondary).frame(width: middle, height: middle)
                    .offset(x: width - middle)
            }
            .frame(height: geometry.size.height)
        }
        .smoothly(value: [now, out ?? -1])
        .accessibilityHidden(true)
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
