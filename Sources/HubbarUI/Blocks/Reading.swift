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
    /// When that limit resets, where a column already says that it is a reset.
    var resets: String?
    /// Whose limit it is, where a budget's limits are told account by account.
    var account: AccountID?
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

    @Environment(\.captionsReserved) private var captionsReserved

    var body: some View {
        Group {
            if !number {
                VStack(alignment: .leading, spacing: 6) {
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
        if legend, figure?.hasRows != true, !reading.parts.isEmpty {
            HStack(spacing: 12) {
                ForEach(reading.parts) { part in
                    HStack(spacing: Scale.line) {
                        Circle().fill(part.color).frame(width: 6, height: 6)
                        Text(verbatim: part.id).foregroundStyle(Palette.caption)
                        Text(verbatim: part.text)
                    }
                }
            }
            .font(Scale.small)
            .lineLimit(1)
        }
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: Scale.gap) {
            if let headline = reading.headline {
                VStack(alignment: .leading, spacing: 2) {
                    Text(reading.title).font(Scale.body.weight(.medium)).foregroundStyle(Palette.caption).lineLimit(1)
                    Text(verbatim: headline.value)
                        .font(Scale.hero)
                        .foregroundStyle(reading.tone.text)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    // Always one caption line, so the menu below keeps its place when the answer changes.
                    Text(verbatim: headline.caption).font(Scale.small).foregroundStyle(Palette.caption)
                }
                .smoothly(value: headline)
            } else {
                // A caption that does not fit beside the title goes under it.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Scale.gap) {
                        title(Scale.body)
                        Spacer(minLength: Scale.gap)
                        caption
                        value(Scale.body.weight(.semibold), unit: Scale.small)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: Scale.gap) {
                            title(Scale.body)
                            Spacer(minLength: Scale.gap)
                            value(Scale.body.weight(.semibold), unit: Scale.small)
                        }
                        caption
                    }
                }
            }
            graphic(height: 44)
        }
    }

    /// Tiles side by side have the same lines, so their numbers, captions and graphs start at the
    /// same height.
    private var tile: some View {
        VStack(alignment: .leading, spacing: 2) {
            title(Scale.small)
            value(Scale.number, unit: Scale.small)
            caption
            if reading.caption == nil, figure != nil, captionsReserved { Text(verbatim: " ").font(Scale.small).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: Scale.gap) { graphic(height: 28) }.padding(.top, 6)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var compact: some View {
        VStack(alignment: .leading, spacing: 1) {
            title(Scale.small)
            value(Scale.compact, unit: Scale.small)
        }
    }

    @ViewBuilder
    private func title(_ font: Font) -> some View {
        if !titleHidden {
            Text(shown.title).font(font).foregroundStyle(Palette.caption).lineLimit(1).minimumScaleFactor(0.85)
        }
    }

    @ViewBuilder
    private var caption: some View {
        // Rows of a table or a ranked list say it themselves.
        if let caption = reading.caption, figure?.hasRows != true {
            Text(caption).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1).minimumScaleFactor(0.85)
        }
    }

    /// The word after the number, unless the title has it already: "Weekly used 4%".
    private var unit: String? {
        shown.unit.flatMap { !titleHidden && shown.title.localizedCaseInsensitiveContains($0) ? nil : $0 }
    }

    private func value(_ font: Font, unit small: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: shown.value)
                .font(font)
                .foregroundStyle(reading.tone.text)
                .contentTransition(.numericText())
                .minimumScaleFactor(0.6)
                .layoutPriority(1)
            if let unit {
                Text(verbatim: unit).font(small).foregroundStyle(Palette.caption)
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
            // A caption that does not fit beside the name goes under it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Scale.gap) {
                    name
                    Spacer(minLength: Scale.gap)
                    caption
                    value
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: Scale.gap) {
                        name
                        Spacer(minLength: Scale.gap)
                        value
                    }
                    caption
                }
            }
            .lineLimit(1)
            if width != .compact, let figure {
                FigureView(figure: figure, size: .menu(height: 22))
            }
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(reading.help)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(reading.window?.label ?? reading.title).font(width == .wide ? Scale.body : Scale.small).foregroundStyle(Palette.caption)
    }

    private var caption: some View {
        reading.caption.map { Text(verbatim: $0).font(Scale.small).foregroundStyle(Palette.caption) }
    }

    @ViewBuilder
    private var value: some View {
        if number {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                // Room for a full limit, so the captions before it line up.
                ColumnText(all: reading.value.hasSuffix("%") ? ["100%"] : []) {
                    Text(verbatim: reading.value).foregroundStyle(reading.tone.text).contentTransition(.numericText())
                }
                .font(Scale.body.weight(.semibold))
                if width != .compact, let unit = reading.unit {
                    Text(verbatim: unit).font(Scale.small).foregroundStyle(Palette.caption)
                }
            }
        }
    }
}
