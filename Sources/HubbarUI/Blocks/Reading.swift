import HubbarCore
import SwiftUI

/// What one block says about its pool, in plain values. Every surface draws from it: a tile in
/// the menu, a header over a graph, a piece of the menu bar, and the tooltip.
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
}

/// A block drawn from its reading, by width:
/// - wide: the title and number on one line, with the graph below at full width;
/// - regular: a tile with the number large, its caption, and a small graph, two to a row;
/// - compact: the title and number only, three to a row.
struct StatView<Graphic: View>: View {
    let reading: Reading
    let width: Block.Width
    @ViewBuilder let graphic: () -> Graphic
    @Environment(\.blockTitleHidden) private var titleHidden

    var body: some View {
        Group {
            switch width {
            case .wide: wide
            case .regular: tile
            case .compact: compact
            }
        }
        .fontDesign(.rounded)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(reading.help)
        .accessibilityElement(children: .combine)
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if !titleHidden {
                    Text(reading.title).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let caption = reading.caption {
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                number(size: 13)
            }
            graphic()
        }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !titleHidden {
                Text(reading.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            number(size: 20)
            if let caption = reading.caption {
                Text(caption).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            graphic()
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var compact: some View {
        VStack(alignment: .leading, spacing: 1) {
            if !titleHidden {
                Text(reading.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            number(size: 15)
        }
    }

    private func number(size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: reading.value)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .foregroundStyle(reading.tone.text)
                .contentTransition(.numericText())
                .minimumScaleFactor(0.6)
                .layoutPriority(1)
            if let unit = reading.unit {
                Text(verbatim: unit).font(size > 14 ? .callout : .caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .smoothly(value: reading.value)
    }
}
