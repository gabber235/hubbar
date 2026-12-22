import HubbarCore
import SwiftUI

/// What one metric says about its subject, in plain values. Every surface draws from it: a tile in
/// the menu, a header over a graph, a list row, a piece of the menu bar, and the tooltip.
struct Reading: Equatable {
    enum Tone: Equatable {
        /// All is well.
        case plain
        /// Nothing to judge yet, like while hubbar is still learning.
        case quiet
        /// Likely fine, but watch it.
        case tight
        /// Runs out, or too far ahead.
        case out
    }

    /// The large form a wide block opens a menu with.
    struct Headline: Equatable {
        var value: String
        var caption: String
    }

    /// What it is: "Pace".
    var title: String
    /// The number: "16%".
    var value: String
    /// A word that belongs with the number: "a day".
    var unit: String?
    /// The menu bar's shorter form of the unit: "/d".
    var barUnit: String?
    /// What the number is measured against: "usual 1.9%".
    var caption: String?
    var tone: Tone = .plain
    /// The explanation, shown as a tooltip.
    var help: String
    /// The answer in a few words, as a list row says it: "38% spare". The number when nil.
    var row: String?
    /// Which limit it is about, for a metric about limits.
    var window: LimitKind?
    /// Whether that limit has to be named, since it is not the weekly one people expect.
    var named = false
    var headline: Headline?
    var graph = Graph()
    /// The parts a legend names.
    var parts: [SegmentBar.Segment] = []
}

/// A metric drawn from its reading, by width:
/// - wide: the title and number on one line, with the graph below at full width;
/// - regular: a tile with the number large, its caption, and a small graph, two to a row;
/// - compact: the title and number only, three to a row.
struct StatView: View {
    let reading: Reading
    let width: Block.Width
    var figure: Figure?
    /// Without its number a metric is its graph alone.
    var number = true
    var legend = false
    @State private var picked: Int?
    @Environment(\.blockTitleHidden) private var titleHidden

    var body: some View {
        Group {
            if !number {
                VStack(alignment: .leading, spacing: 4) {
                    if figure?.hasRows == true { ListTitle(text: reading.title) }
                    graphic(height: 28)
                }
            } else {
                switch width {
                case .wide: wide
                case .regular: tile
                case .compact: compact
                }
            }
        }
        .fontDesign(.rounded)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(reading.help)
        .accessibilityElement(children: .combine)
    }

    /// The value pointed at in the graph, or the reading itself.
    private var shown: Reading {
        guard let picked, case let .columns(series) = figure, let point = series.points[safe: picked] else { return reading }
        var shown = reading
        shown.title = point.title
        shown.value = point.value
        shown.unit = nil
        return shown
    }

    @ViewBuilder
    private func graphic(height: CGFloat) -> some View {
        if let figure {
            FigureView(figure: figure, size: .menu(height: height), picked: $picked)
        }
        if legend, !reading.parts.isEmpty {
            HStack(spacing: 12) {
                ForEach(reading.parts) { part in
                    HStack(spacing: 4) {
                        Circle().fill(part.color).frame(width: 6, height: 6)
                        Text(verbatim: part.id).foregroundStyle(.secondary)
                        Text(verbatim: part.text)
                    }
                }
            }
            .font(.caption)
            .lineLimit(1)
        }
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let headline = reading.headline {
                VStack(alignment: .leading, spacing: 3) {
                    Text(reading.title).font(.callout).foregroundStyle(.secondary)
                    Text(verbatim: headline.value)
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(reading.tone.text)
                        .contentTransition(.numericText())
                    // Always one caption line, so the menu below keeps its place when the answer changes.
                    Text(verbatim: headline.caption).font(.caption).foregroundStyle(.secondary)
                }
                .smoothly(value: headline)
            } else {
                // A caption that does not fit beside the title goes under it.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        title(.callout)
                        Spacer(minLength: 8)
                        caption(.caption)
                        value(size: 13)
                    }
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            title(.callout)
                            Spacer(minLength: 8)
                            value(size: 13)
                        }
                        caption(.caption)
                    }
                }
            }
            graphic(height: 44)
        }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 2) {
            title(.caption)
            value(size: 20)
            caption(.caption2)
            Spacer(minLength: 6)
            VStack(alignment: .leading, spacing: 8) { graphic(height: 28) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var compact: some View {
        VStack(alignment: .leading, spacing: 1) {
            title(.caption)
            value(size: 15)
        }
    }

    @ViewBuilder
    private func title(_ font: Font) -> some View {
        if !titleHidden {
            Text(shown.title).font(font).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    @ViewBuilder
    private func caption(_ font: Font) -> some View {
        if let caption = reading.caption {
            Text(caption).font(font).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func value(size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: shown.value)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .foregroundStyle(reading.tone.text)
                .contentTransition(.numericText())
                .minimumScaleFactor(0.6)
                .layoutPriority(1)
            if let unit = shown.unit {
                Text(verbatim: unit).font(size > 14 ? .callout : .caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .smoothly(value: shown.value)
    }
}

/// A metric's reading of one quota window, where a block shows them all under each other.
struct WindowStatView: View {
    let reading: Reading
    let width: Block.Width
    var figure: Figure?
    var number = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(reading.window?.label ?? reading.title)
                    .font(width == .wide ? .callout : .caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                if width == .wide, let caption = reading.caption {
                    Text(verbatim: caption).font(.caption).foregroundStyle(.secondary)
                }
                if number {
                    Text(verbatim: reading.value)
                        .font(.system(size: width == .compact ? 13 : 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(reading.tone.text)
                        .contentTransition(.numericText())
                    if width != .compact, let unit = reading.unit {
                        Text(verbatim: unit).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .lineLimit(1)
            if width != .wide, let caption = reading.caption {
                Text(verbatim: caption).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            if width != .compact, let figure {
                FigureView(figure: figure, size: .menu(height: 22))
            }
        }
        .fontDesign(.rounded)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(reading.help)
    }
}
