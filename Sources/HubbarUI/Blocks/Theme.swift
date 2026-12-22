import AppKit
import Charts
import HubbarCore
import SwiftUI

/// hubbar's few colors, each with one meaning, tuned for light and dark.
enum Palette {
    /// Room that is used: the one strong color, so "how much is gone" is what the eye finds first.
    static let used = adaptive(light: (0.10, 0.52, 0.50), dark: (0.36, 0.78, 0.72))
    /// Where usual days would take things: the used color, faint.
    static let usual = used.opacity(0.28)
    /// Tight: likely fine, but watch it.
    static let tight = adaptive(light: (0.80, 0.52, 0.06), dark: (0.96, 0.70, 0.29))
    /// Runs out before the reset.
    static let out = adaptive(light: (0.80, 0.25, 0.22), dark: (0.96, 0.45, 0.40))
    /// The empty part of a bar or ring.
    static let track = Color.primary.opacity(0.09)
    /// Model families, in order of spend: calm hues that stay apart from the status colors.
    static let series = [
        used,
        adaptive(light: (0.33, 0.38, 0.72), dark: (0.55, 0.60, 0.93)),
        adaptive(light: (0.62, 0.50, 0.33), dark: (0.80, 0.69, 0.50)),
        adaptive(light: (0.45, 0.49, 0.55), dark: (0.62, 0.66, 0.72)),
    ]

    /// Sticky notes on the studio canvas: warm paper in light mode, a dim amber card in dark mode,
    /// with text that keeps its contrast on both.
    static let noteFill = adaptive(light: (1.00, 0.957, 0.80), dark: (0.24, 0.21, 0.12))
    static let noteBorder = adaptive(light: (0.941, 0.878, 0.627), dark: (0.42, 0.37, 0.20))
    static let noteText = adaptive(light: (0.29, 0.247, 0.07), dark: (0.98, 0.92, 0.72))

    /// The tint behind a canvas area.
    static func tint(_ tint: CanvasTint) -> Color {
        switch tint {
        case .indigo: series(1)
        case .green: used
        case .gray: series(3)
        case .orange: tight
        }
    }

    static func series(_ index: Int) -> Color {
        series[min(index, series.count - 1)]
    }

    private static func adaptive(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }
}

extension Reading.Tone {
    /// The color of the number itself.
    var text: Color {
        switch self {
        case .plain: .primary
        case .quiet: .secondary
        case .tight: Palette.tight
        case .out: Palette.out
        }
    }

    /// The color of a fill that goes with the number: the used color while all is well.
    var fill: Color {
        switch self {
        case .plain, .quiet: Palette.used
        case .tight: Palette.tight
        case .out: Palette.out
        }
    }
}

/// A thin capsule filled from the left, with an optional tick for where usual days would be.
struct Meter: View {
    /// From 0 to 1.
    let value: Double
    var tick: Double?
    var color: Color = Palette.used
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule().fill(color)
                    .frame(width: value > 0 ? max(height, width * Self.clamp(value)) : 0)
                if let tick {
                    Capsule().fill(Color.primary.opacity(0.75))
                        .frame(width: 2, height: height + 6)
                        .offset(x: width * Self.clamp(tick) - 1)
                }
            }
        }
        .frame(height: height)
        .padding(.vertical, tick == nil ? 0 : 3)
        .smoothly(value: [value, tick ?? -1])
    }

    static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
}

/// A capsule bar made of segments laid end to end, each a share of 100.
struct SegmentBar: View {
    struct Segment: Identifiable, Equatable {
        let id: String
        let value: Double
        let color: Color
        /// What it amounts to, where that says more than its share.
        var amount: String?
        var text: String { amount ?? value.percent }
    }

    let segments: [Segment]
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(segments) { segment in
                    Rectangle().fill(segment.color)
                        .frame(width: geometry.size.width * min(max(segment.value, 0), 100) / 100)
                }
                Spacer(minLength: 0)
            }
            .background(Palette.track)
            .clipShape(Capsule())
        }
        .frame(height: height)
        .smoothly(value: segments.map(\.value))
    }
}

/// A small line of values with a soft gradient beneath it.
struct Sparkline: View {
    let values: [Double]
    var color: Color = Palette.used
    var line: CGFloat = 1.5

    var body: some View {
        Chart(Array(values.enumerated()), id: \.offset) { index, value in
            AreaMark(x: .value("Day", index), y: .value("Value", value))
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.32), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Day", index), y: .value("Value", value))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: line, lineCap: .round))
                .interpolationMethod(.monotone)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .accessibilityHidden(true)
    }
}

/// A small ring that fills clockwise from the top.
struct Ring: View {
    let value: Double
    var color: Color = Palette.used
    var size: CGFloat = 14
    var line: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle().stroke(Palette.track, lineWidth: line)
            Circle().trim(from: 0, to: Meter.clamp(value))
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .padding(line / 2)
        .smoothly(value: value)
    }
}

extension View {
    /// Animates changes of `value` with a calm spring, or not at all under Reduce Motion.
    func smoothly(value: some Equatable) -> some View {
        modifier(Smoothly(value: value))
    }
}

private struct Smoothly<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .smooth(duration: 0.45), value: value)
    }
}

/// A row that lights up under the pointer, so it reads as something to point at.
struct HoverHighlight: ViewModifier {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(hovering ? 0.06 : 0)))
            .padding(.horizontal, -8)
            .onHover { inside in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hovering = inside }
            }
    }
}

/// The small grey label over a list, like "Budgets".
struct ListTitle: View {
    let text: String
    @Environment(\.blockTitleHidden) private var hidden

    var body: some View {
        if !hidden {
            Text(text).font(.caption).foregroundStyle(.secondary).padding(.bottom, 2)
        }
    }
}

extension EnvironmentValues {
    /// Set where something else already names the block, like a palette tile.
    @Entry var blockTitleHidden = false
}
