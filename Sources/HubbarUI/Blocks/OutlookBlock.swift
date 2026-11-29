import HubbarCore
import SwiftUI

/// If the rest goes like usual days: when the pool runs out, or how much is left unused at the
/// reset. Wide is the menu's headline answer.
@MainActor
enum OutlookBlock {
    static let help = "If the rest of this window goes like your usual days: how much room is left unused at the reset, or when the pool runs out."

    /// Counting down (the usual way), it reads what stays spare at the reset; counting up, how much
    /// will be used by then.
    static func reading(_ pool: Pool, _ content: MenuContent, down: Bool = true) -> Reading? {
        guard let outlook = content.outlooks[pool.id] else {
            return Reading(title: pool.name, value: "learning", tone: .quiet, help: help)
        }
        if let out = outlook.runsOutAt {
            let soon = out.timeIntervalSince(content.now) < 86_400
            return Reading(title: pool.name, value: soon ? content.moment(out) : content.weekday(out), caption: "Runs out \(content.moment(out))", tone: .out, help: help)
        }
        return Reading(
            title: pool.name, value: (down ? outlook.spare : 100 - outlook.spare).percent, unit: down ? "spare" : "by reset",
            caption: "\(((1 - outlook.runOutChance) * 100).percent) likely, if the rest goes like usual days",
            tone: tone(outlook), help: help
        )
    }

    /// The answer in a few words, as a list row says it: "38% spare", "Runs out Tue", "learning".
    static func answer(_ pool: Pool, _ content: MenuContent) -> String {
        guard let outlook = content.outlooks[pool.id] else { return "learning" }
        if let out = outlook.runsOutAt {
            return "Runs out \(out.timeIntervalSince(content.now) < 86_400 ? content.moment(out) : content.weekday(out))"
        }
        return "\(outlook.spare.percent) spare"
    }

    /// Used now (solid) and what usual days add before the reset (soft); a pool that runs out
    /// fills to the end in its warning color.
    static func segments(_ pool: Pool, _ content: MenuContent) -> [SegmentBar.Segment] {
        let outlook = content.outlooks[pool.id]
        let used = content.used(pool) ?? 0
        let headed = outlook.map { $0.runsOutAt != nil ? 100 : 100 - $0.spare } ?? used
        let color = tone(outlook).fill
        return [
            .init(id: "used", value: used, color: color),
            .init(id: "usual", value: max(0, min(headed, 100) - used), color: color.opacity(0.28)),
        ]
    }

    static func figure(_ pool: Pool, _ content: MenuContent) -> Figure? {
        .segments(segments(pool, content))
    }

    /// Plain when there is room, tight when running out is a real chance, out when it runs out.
    static func tone(_ outlook: PoolOutlook?) -> Reading.Tone {
        guard let outlook else { return .quiet }
        if outlook.runsOutAt != nil { return .out }
        return outlook.runOutChance >= 0.2 ? .tight : .plain
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            let down = block.countsDown(on: .menu)
            if let pool = content.pool(block.subject), let reading = OutlookBlock.reading(pool, content, down: down) {
                let look = block.look(on: .menu)
                if block.width == .wide {
                    VStack(alignment: .leading, spacing: 10) {
                        headline(pool, reading, down: down)
                        if let figure = OutlookBlock.figure(pool, content), look != .none {
                            FigureView(figure: figure, look: look)
                        }
                    }
                } else {
                    StatView(reading: reading, width: block.width) {
                        if let figure = OutlookBlock.figure(pool, content) {
                            FigureView(figure: figure, look: look)
                        }
                    }
                }
            }
        }

        private func headlineCaption(_ outlook: PoolOutlook?, _ reading: Reading) -> String {
            guard let outlook else { return "learning your usual days" }
            guard outlook.runsOutAt != nil else { return reading.caption ?? "" }
            return "\((outlook.runOutChance * 100).percent) likely, if the rest goes like usual days"
        }

        /// The menu's headline: the pool, the answer large, and how sure it is.
        private func headline(_ pool: Pool, _ reading: Reading, down: Bool) -> some SwiftUI.View {
            let outlook = content.outlooks[pool.id]
            return VStack(alignment: .leading, spacing: 3) {
                Text(pool.name).font(.callout).foregroundStyle(.secondary)
                Group {
                    if let out = outlook?.runsOutAt {
                        Text(verbatim: "Runs out \(content.moment(out))")
                    } else if let outlook {
                        Text(verbatim: down ? "\(outlook.spare.percent) to spare" : "\((100 - outlook.spare).percent) by reset")
                    } else {
                        Text(verbatim: "Learning")
                    }
                }
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundStyle(reading.tone.text)
                .contentTransition(.numericText())
                // Always one caption line, so the menu below keeps its place when the answer changes.
                Text(verbatim: headlineCaption(outlook, reading)).font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
            .smoothly(value: outlook)
            .help(OutlookBlock.help)
        }
    }
}

/// A pool as a bar in three zones: used now (solid), what usual days add before the reset (soft),
/// and what stays spare (empty). A pool that runs out fills to the end in its warning color.
struct PoolMeter: View {
    let pool: Pool
    let content: MenuContent
    var height: CGFloat = 6

    var body: some View {
        SegmentBar(segments: OutlookBlock.segments(pool, content), height: height)
    }
}
