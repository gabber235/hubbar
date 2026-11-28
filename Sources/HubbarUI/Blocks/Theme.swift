import AppKit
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

    private static func adaptive(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }
}

/// The line on top of most blocks: a quiet title on the left, the value on the right, and an
/// explanation as a tooltip on the whole line.
struct BlockHeader: View {
    let title: String
    let value: Text?
    var detail: Text?
    var color: Color = .primary
    var help: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let detail {
                detail.font(.callout).foregroundStyle(.secondary)
            }
            if let value {
                value.font(.callout.weight(.semibold)).foregroundStyle(color)
                    .contentTransition(.numericText())
            }
        }
        .fontDesign(.rounded)
        .monospacedDigit()
        .contentShape(Rectangle())
        .help(help)
    }
}

/// A capsule bar made of segments laid end to end, each a share of 100.
struct SegmentBar: View {
    struct Segment: Identifiable {
        let id: String
        let value: Double
        let color: Color
    }

    let segments: [Segment]
    var height: CGFloat = 8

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

/// A small ring that fills clockwise from the top.
struct Ring: View {
    let value: Double
    var color: Color = Palette.used
    var size: CGFloat = 16
    var line: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(Palette.track, lineWidth: line)
            Circle().trim(from: 0, to: min(max(value, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .smoothly(value: value)
    }
}

/// A row that lights up under the pointer, so it reads as something to point at.
struct HoverHighlight: ViewModifier {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hovering ? 0.06 : 0)))
            .padding(.horizontal, -8)
            .onHover { inside in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hovering = inside }
            }
    }
}
