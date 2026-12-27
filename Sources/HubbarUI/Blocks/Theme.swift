import AppKit
import Charts
import HubbarCore
import SwiftUI

/// The one scale everything in a menu, a hover panel and the menu bar is set in. Four sizes of text,
/// three steps of space and one thickness of bar, so blocks from any mix read as one design.
enum Scale {
    /// The answer a menu opens with.
    static let hero = Font.system(size: 26, weight: .semibold)
    /// The number of a tile.
    static let number = Font.system(size: 20, weight: .semibold)
    /// The number of a compact tile.
    static let compact = Font.system(size: 15, weight: .semibold)
    /// Names, and the title and number of a wide block.
    static let body = Font.system(size: 13)
    /// Everything that explains: titles over tiles, captions, limits, tables.
    static let small = Font.system(size: 11)

    static let bar: CGFloat = 5
    /// Between lines that belong together.
    static let line: CGFloat = 4
    /// Between the parts of one line, or a text and its graph.
    static let gap: CGFloat = 8
    /// Between blocks, and from a menu's edge to what is in it.
    static let block: CGFloat = 18
}

/// Whether the person asks for more contrast. SwiftUI gives a dynamic color the plain appearance
/// even then, so the palette asks the system itself.
public enum Contrast {
    /// Set by a still, which must not depend on how this Mac is set.
    @TaskLocal public static var forced: Bool?
    static var isIncreased: Bool { forced ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
}

/// hubbar's few colors, each with one meaning, tuned for light and dark, and stronger where the
/// person asks for more contrast.
enum Palette {
    /// Room that is used: the one strong color, so "how much is gone" is what the eye finds first.
    static let used = adaptive(light: (0.10, 0.52, 0.50), dark: (0.36, 0.78, 0.72))
    /// Where usual days would take things: the used color, faint.
    static var usual: Color { soft(used) }
    /// Words that explain, beside the ones that answer. Darker than the system's secondary, which
    /// is too faint for small text.
    static let caption = adaptive(light: .init(0, 0, 0, 0.62), dark: .init(1, 1, 1, 0.64), light: .init(0, 0, 0, 0.85), dark: .init(1, 1, 1, 0.9))
    /// Tight: likely fine, but watch it.
    static let tight = adaptive(light: (0.80, 0.52, 0.06), dark: (0.96, 0.70, 0.29))
    /// The same as text: small letters need more contrast than a bar.
    static let tightText = adaptive(light: (0.60, 0.36, 0.00), dark: (0.96, 0.70, 0.29))
    /// Runs out before the reset.
    static let out = adaptive(light: (0.80, 0.25, 0.22), dark: (0.96, 0.45, 0.40))
    /// What someone is looking into.
    static let picked = Color.accentColor.opacity(0.24)
    /// Code: the language's own words, what is called, and text in quotes.
    static let keyword = adaptive(light: (0.52, 0.22, 0.66), dark: (0.81, 0.61, 0.94))
    static let call = adaptive(light: (0.11, 0.38, 0.71), dark: (0.53, 0.73, 0.97))
    static let quoted = adaptive(light: (0.54, 0.29, 0.07), dark: (0.88, 0.66, 0.47))
    /// The empty part of a bar or ring.
    static let track = adaptive(light: .init(0, 0, 0, 0.09), dark: .init(1, 1, 1, 0.13), light: .init(0, 0, 0, 0.3), dark: .init(1, 1, 1, 0.35))

    /// What is not there yet, in the color it will have: the forecast behind what is used.
    static func soft(_ color: Color) -> Color { color.opacity(Contrast.isIncreased ? 0.6 : 0.34) }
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
        let (light, dark) = (Ink(light.0, light.1, light.2, 1), Ink(dark.0, dark.1, dark.2, 1))
        return adaptive(light: light, dark: dark, light: light.stronger(by: 0.25, toward: 0), dark: dark.stronger(by: 0.25, toward: 1))
    }

    private struct Ink {
        let red, green, blue, alpha: Double
        init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) { (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha) }
        func stronger(by share: Double, toward end: Double) -> Ink {
            Ink(red + (end - red) * share, green + (end - green) * share, blue + (end - blue) * share, alpha)
        }
        var color: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
    }

    /// The second pair is for Increase Contrast.
    private static func adaptive(light: Ink, dark: Ink, light strongLight: Ink, dark strongDark: Ink) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return if Contrast.isIncreased { isDark ? strongDark.color : strongLight.color } else { isDark ? dark.color : light.color }
        })
    }
}

extension Reading.Tone {
    /// The color of the number itself.
    var text: Color {
        switch self {
        case .plain: .primary
        case .quiet: Palette.caption
        case .tight: Palette.tightText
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
    var height: CGFloat = Scale.bar
    var track: Color = Palette.track

    var body: some View {
        Capsule().fill(track)
            .overlay {
                GeometryReader { geometry in
                    Capsule().fill(color)
                        .frame(width: value > 0 ? max(height, geometry.size.width * Self.clamp(value)) : 0)
                }
            }
            .overlay { tick.map { Tick(at: Self.clamp($0)) } }
            .frame(height: height)
            .smoothly(value: [value, tick ?? -1])
    }

    static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }
}

/// A mark across a bar. It stands out above and below without making the bar taller, so bars with
/// and without one line up.
struct Tick: View {
    /// From 0 to 1.
    let at: Double

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(Color.primary.opacity(0.8))
                .frame(width: 2, height: geometry.size.height + 5)
                .position(x: min(max(geometry.size.width * at, 1), geometry.size.width - 1), y: geometry.size.height / 2)
        }
    }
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
    var height: CGFloat = Scale.bar

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                    let width = geometry.size.width * min(max(segment.value, 0), 100) / 100
                    // Any use at all shows, as in a plain bar.
                    Rectangle().fill(segment.color).frame(width: index == 0 && segment.value > 0 ? max(height, width) : width)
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
    /// A mark to compare the value with.
    var tick: Double?
    /// How far it is expected to come, drawn softer.
    var then: Double?

    var body: some View {
        ZStack {
            Circle().stroke(Palette.track, lineWidth: line)
            if let then, then > value { arc(from: 0, to: then, Palette.soft(color)) }
            arc(from: 0, to: value, color)
            if let tick { arc(from: tick - 0.02, to: tick + 0.02, .primary, cap: .butt) }
        }
        .frame(width: size, height: size)
        .padding(line / 2)
        .smoothly(value: value)
    }

    private func arc(from start: Double, to end: Double, _ color: Color, cap: CGLineCap = .round) -> some View {
        Circle().trim(from: Meter.clamp(start), to: Meter.clamp(end)).stroke(color, style: StrokeStyle(lineWidth: line, lineCap: cap)).rotationEffect(.degrees(-90))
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

/// Text in a column of a list: as wide as the widest of `all` the rows say there, so the column
/// starts and ends at one place in every row. Nothing is measured, so it is right the first time.
struct ColumnText<Content: View>: View {
    let all: Set<String>
    var alignment = Alignment.trailing
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: alignment) {
            ForEach(all.sorted(), id: \.self) { Text(verbatim: $0).lineLimit(1).hidden() }
            content.lineLimit(1)
        }
    }
}

/// The small grey label over a list, like "Budgets".
struct ListTitle: View {
    let text: String
    @Environment(\.blockTitleHidden) private var hidden

    var body: some View {
        if !hidden {
            Text(text).font(Scale.small.weight(.medium)).foregroundStyle(Palette.caption).padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

extension EnvironmentValues {
    /// Set where something else already names the block, like a palette tile.
    @Entry var blockTitleHidden = false
    /// Set where a heading or a row above already says whom the block is about.
    @Entry var subjectNamed = false
    /// Set where a tile beside this one has a caption, so graphs side by side start at one height.
    @Entry var captionsReserved = false
}
