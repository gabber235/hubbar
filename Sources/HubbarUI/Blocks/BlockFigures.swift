import HubbarCore
import SwiftUI

extension BlockView {
    /// What the block's graph draws in the look it is set to on `surface`, counted the way it is
    /// set there. Nil when the look draws nothing, the data is not known yet, or the kind draws
    /// that look itself (the day curve, the days and past days columns in the menu).
    @MainActor
    static func figure(_ block: Block, _ content: MenuContent, on surface: Surface = .menu) -> Figure? {
        guard let pool = content.pool(block.subject) else { return nil }
        let look = block.look(on: surface)
        let down = block.countsDown(on: surface)
        let stats = content.stats[pool.id]
        let outlook = content.outlooks[pool.id]
        switch block.kind {
        case .used:
            guard let used = content.used(pool) else { return nil }
            let share = (down ? 100 - used : used) / 100
            return switch look {
            case .bar: .bar(share)
            case .ring: .ring(share)
            case .battery: .battery(share)
            case .cells: .cells(share)
            case .againstTime: .bar(share, tick: content.windowProgress(pool).map { down ? 1 - $0 : $0 })
            default: nil
            }

        case .outlook, .gauge:
            let tone = OutlookBlock.tone(outlook)
            let headed = outlook.map { $0.runsOutAt != nil ? 100 : 100 - $0.spare } ?? content.used(pool) ?? 0
            let dial = Figure.dial(headed / 100, zones: [0.85, 0.98, 1])
            switch look {
            case .bar: return .segments(OutlookBlock.segments(pool, content))
            case .dial: return dial
            case .symbol: return .symbol(GaugeBlock.symbol(outlook), color: tone.fill)
            case .light: return .light(tone)
            case .dot: return .dot(tone.fill)
            case .forecast, .timeline:
                guard let now = content.windowProgress(pool), let length = content.windowLength(pool) else { return nil }
                let out = outlook?.runsOutAt.map { now + $0.timeIntervalSince(content.now) / length }
                guard look == .timeline else {
                    return .forecast(now: now, used: content.used(pool) ?? 0, headed: headed, out: out, color: tone.fill)
                }
                let labels = TimelineLabels(
                    end: content.resetsAt(pool).map { "resets \(content.weekday($0))" } ?? "reset",
                    outcome: outlook.flatMap { $0.runsOutAt == nil ? "\($0.spare.percent) spare" : nil },
                    out: outlook?.runsOutAt.map { "runs out \(content.moment($0))" }
                )
                return .timeline(now: now, out: out, color: tone.fill, labels: labels)
            default: return nil
            }

        case .pace:
            guard let used = content.used(pool) else { return nil }
            let usual = stats?.usualUsed
            let color = (PaceBlock.reading(pool, content)?.tone ?? .plain).fill
            // A gap of 10 points either way fills the scale.
            let gap = usual.map { (used - $0) / 10 }
            return switch look {
            case .bar: .bar(used / 100, tick: usual.map { $0 / 100 }, color: color)
            case .aheadBehind: gap.map { .diverging($0, color: color) }
            case .speedometer: gap.map { .speedometer($0, color: color) }
            case .arrow: usual.map { .arrow(abs(used - $0) < 1 ? 0 : used > $0 ? 1 : -1, color: color) }
            default: nil
            }

        case .perDay:
            guard let perDay = content.perDay(pool) else { return nil }
            let usual = PerDayBlock.usualDay(pool, content)
            let top = max(perDay, usual ?? 0, .leastNonzeroMagnitude) * 1.2
            let color = (PerDayBlock.reading(pool, content)?.tone ?? .plain).fill
            let daysLeft = content.resetsAt(pool).map { Int(($0.timeIntervalSince(content.now) / 86_400).rounded(.up)) } ?? 1
            return switch look {
            case .bar: .bar(perDay / top, tick: usual.map { $0 / top }, color: color)
            case .compare: .pair(perDay / top, (usual ?? 0) / top, color: color)
            case .daysLeft: .allowance(days: daysLeft, level: perDay / top, usual: usual.map { $0 / top }, color: color)
            default: nil
            }

        case .today:
            guard let stats else { return nil }
            let color = (TodayBlock.reading(pool, content)?.tone ?? .plain).fill
            let usual = stats.usualToday
            let top = max(stats.spentToday, usual ?? 0, 0.01) * 1.25
            return switch look {
            case .bar: .bar(stats.spentToday / top, tick: usual.map { $0 / top }, color: color)
            case .hours: .hours(today: stats.todayHours, usual: stats.usualHours, color: color)
            default: nil
            }

        case .spend:
            guard let stats, stats.hasDollarSpend else { return nil }
            let dollars = stats.pastDays.map(\.dollars)
            return switch look {
            case .line: .line(dollars)
            case .columns: .columns(dollars)
            case .total: .line(dollars.reduce(into: []) { $0.append(($0.last ?? 0) + $1) })
            default: nil
            }

        case .models:
            guard let shares = ModelsBlock.shares(pool, content) else { return nil }
            let segments = shares.enumerated().map { index, share in SegmentBar.Segment(id: share.model, value: share.part, color: Palette.series(index)) }
            return switch look {
            case .bar: .segments(segments)
            case .ring: .donut(segments)
            case .list: .list(segments)
            default: nil
            }

        case .chance:
            guard let outlook else { return nil }
            let chance = outlook.runOutChance
            let share = down ? 1 - chance : chance
            let color = down ? Palette.used : OutlookBlock.tone(outlook).fill
            return switch look {
            case .bar: .bar(share, color: color)
            case .ring: .ring(share, color: color)
            case .dots: .dots(share, color: color)
            // The dial always shows the risk, so its zones keep their meaning.
            case .dial: .dial(chance, zones: [0.2, 0.5, 1])
            default: nil
            }

        case .reset:
            guard let progress = content.windowProgress(pool) else { return nil }
            let days = max(1, Int(((content.windowLength(pool) ?? 86_400) / 86_400).rounded()))
            return switch look {
            case .bar: .bar(down ? 1 - progress : progress, color: Color.secondary.opacity(0.6))
            case .timer: .timer(1 - progress)
            case .strip: .strip(days: days, today: min(days - 1, Int(progress * Double(days))))
            default: nil
            }

        case .days:
            guard let outlook, !outlook.days.isEmpty else { return nil }
            let days = Array(outlook.days.prefix(surface == .menuBar ? 7 : DaysBlock.count(block)))
            let used = content.used(pool) ?? 0
            switch look {
            case .columns where surface == .menuBar: return .columns(days.map(\.usualPercent), color: Palette.used)
            case .line: return .line(days.map(\.usualPercent))
            case .filling:
                return .filling(used: used, days: days.map { Piece(label: String(content.weekday($0.start).prefix(2)), value: $0.usualPercent) }, color: OutlookBlock.tone(outlook).fill)
            default: return nil
            }

        case .pastDays:
            guard let stats, !stats.pastDays.isEmpty else { return nil }
            let amounts = stats.pastDays.suffix(surface == .menuBar ? 7 : DaysBlock.count(block)).map { stats.percent($0.dollars) ?? $0.dollars }
            return switch look {
            case .columns where surface == .menuBar: .columns(amounts)
            case .heat: .heat(amounts)
            case .line: .line(amounts)
            default: nil
            }

        default:
            return nil
        }
    }
}
