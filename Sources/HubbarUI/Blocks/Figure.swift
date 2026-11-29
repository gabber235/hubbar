import HubbarCore
import SwiftUI

/// A block's data in a form any look can draw: a share of a whole with an optional tick for
/// usual, shares laid end to end, or a run of values with the latest last.
enum Figure: Equatable {
    case share(Double, tick: Double? = nil, color: Color = Palette.used)
    case segments([SegmentBar.Segment])
    case series([Double], color: Color = Palette.used)
}

/// Draws a figure in a look, at menu size or, when `small`, menu bar size. A look that does not
/// fit the figure draws nothing.
struct FigureView: View {
    let figure: Figure
    let look: Look
    var small = false
    /// How tall a line or columns stand in the menu.
    var height: CGFloat = 28

    var body: some View {
        switch (look, figure) {
        case let (.bar, .share(value, tick, color)):
            Meter(value: value, tick: tick, color: color, height: small ? 5 : 6).frame(width: small ? 24 : nil)
        case let (.bar, .segments(segments)):
            SegmentBar(segments: segments, height: small ? 5 : 6).frame(width: small ? 24 : nil)
        case let (.ring, .share(value, _, color)):
            Ring(value: value, color: color, size: small ? 11 : 26, line: small ? 2 : 4)
        case let (.ring, .segments(segments)):
            SegmentRing(segments: segments, size: small ? 11 : 26, line: small ? 2 : 4)
        case let (.dial, .share(value, _, color)):
            Dial(value: value, color: color, size: small ? 15 : 34)
        case let (.dial, .segments(segments)):
            Dial(value: segments.reduce(0) { $0 + $1.value } / 100, color: segments.first?.color ?? Palette.used, size: small ? 15 : 34)
        case let (.line, .series(values, color)):
            Sparkline(values: values, color: color, line: small ? 1.2 : 1.5)
                .frame(width: small ? 22 : nil, height: small ? 12 : height)
        case let (.columns, .series(values, color)):
            Columns(values: values, color: color, spacing: small ? 1 : 3)
                .frame(width: small ? 22 : nil, height: small ? 12 : height)
        default:
            EmptyView()
        }
    }
}

/// An arc of three quarters, filled from the lower left, with a needle at the value.
struct Dial: View {
    let value: Double
    var color: Color = Palette.used
    var size: CGFloat = 34

    var body: some View {
        let line = max(2, size / 9)
        let value = Meter.clamp(value)
        ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(Palette.track, style: StrokeStyle(lineWidth: line, lineCap: .round))
            Circle().trim(from: 0, to: 0.75 * value)
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
            Capsule().fill(Color.primary.opacity(0.8))
                .frame(width: size * 0.36, height: max(1.5, line * 0.55))
                .offset(x: size * 0.18)
                .rotationEffect(.degrees(270 * value))
            Circle().fill(Color.primary.opacity(0.8)).frame(width: line * 1.2, height: line * 1.2)
        }
        .rotationEffect(.degrees(135))
        .frame(width: size, height: size)
        .padding(line / 2)
        .smoothly(value: value)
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

/// One rounded column per value, the latest in full color and the rest soft.
struct Columns: View {
    let values: [Double]
    var color: Color = Palette.used
    var spacing: CGFloat = 3

    var body: some View {
        let top = max(values.max() ?? 0, .leastNonzeroMagnitude)
        GeometryReader { geometry in
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    RoundedRectangle(cornerRadius: min(2, spacing))
                        .fill(index == values.count - 1 ? color : color.opacity(0.35))
                        .frame(height: max(1, geometry.size.height * value / top))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .smoothly(value: values)
        .accessibilityHidden(true)
    }
}
