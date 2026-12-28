import SwiftUI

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

/// One rounded column per value, the latest in full color and the rest soft, with an optional
/// dashed average. For days ahead every column is soft, over what today has used already.
struct Columns: View {
    let series: Series
    var small = false
    /// Whether each column's name stands under it.
    var labels = false
    var picked: Binding<Int?>?

    /// The value pointed at, and how far along the columns it stands from 0 to 1.
    private var reading: (point: Series.Point, place: Double)? {
        guard let index = picked?.wrappedValue, series.points.indices.contains(index) else { return nil }
        return (series.points[index], (Double(index) + 0.5) / Double(series.values.count))
    }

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
                .opacity(reading == nil ? 1 : 0)
                .overlay { if let reading { Reading(point: reading.point, place: reading.place) } }
            }
        }
        .smoothly(value: values)
        .accessibilityHidden(true)
    }
}

/// What a column says, under it in place of the names, so it never covers a column.
private struct Reading: View {
    let point: Series.Point
    let place: Double

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Text(verbatim: "\(point.title) \(point.value)").font(Scale.small.weight(.medium)).fixedSize()
                    .alignmentGuide(.leading) { -min(max(width * place - $0.width / 2, 0), max(width - $0.width, 0)) }
            }
            .frame(width: width, height: geometry.size.height, alignment: .leading)
        }
    }
}

/// Long machine histories can fill a whole tile with gaps alone. Reserve at least
/// two thirds of each sample's share of the available width for its mark.
private func seriesGap(width: CGFloat, count: Int, small: Bool) -> CGFloat {
    min(small ? 1 : 3, width / CGFloat(max(1, count)) / 3)
}
