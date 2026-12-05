import HubbarCore
import SwiftUI

// The blocks that are one number with a small graph. Each says what it reads (`reading`) and what
// its graph shows (`figure`), which any look the block offers can draw, in the menu and the menu
// bar alike.

/// How much of the pool's window is used now.
@MainActor
enum UsedBlock {
    /// Counting down, it reads what is left instead.
    static func reading(_ pool: Pool, _ content: MenuContent, down: Bool = false) -> Reading? {
        guard let used = content.used(pool) else { return nil }
        return Reading(
            title: down ? "Left" : "Used", value: (down ? 100 - used : used).percent, unit: down ? "left" : "used", barUnit: nil,
            caption: content.resetsAt(pool).map { "resets \(content.moment($0))" },
            help: down ? "How much of \(pool.name)'s window is left now." : "How much of \(pool.name)'s window is used now."
        )
    }

}

/// How much of the window is used against what usual days would have used by now: the answer to
/// "am I ahead of my normal?". The bar is now; the tick is where usual days would be.
@MainActor
enum PaceBlock {
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        guard let used = content.used(pool) else { return nil }
        let help = "How much of this window is used, against what your usual days would have used by this point. The bar is now, the tick is usual."
        guard let usual = content.stats[pool.id]?.usualUsed else {
            return Reading(title: "Pace", value: "learning", tone: .quiet, help: help)
        }
        let gap = used - usual
        return Reading(
            title: "Pace",
            value: abs(gap) < 1 ? "on pace" : "\(gap > 0 ? "+" : "−")\(abs(gap).share)",
            caption: "\(used.share) used, usual \(usual.share)",
            tone: gap >= 10 ? .tight : .plain,
            help: help
        )
    }

}

/// How much a day can take from now on and still use the room up by the reset, against what a
/// usual day takes: the answer to "can I use more?".
@MainActor
enum PerDayBlock {
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        guard let perDay = content.perDay(pool) else { return nil }
        let usual = usualDay(pool, content)
        return Reading(
            title: "Can use", value: perDay.share, unit: "a day", barUnit: "/d",
            caption: usual.map { "usual \($0.share)" },
            tone: usual.map { perDay < $0 ? .tight : .plain } ?? .plain,
            help: "How much each day can use from now on and still use all the room by the reset. The tick is what a usual day uses; more than that means room to push."
        )
    }

    /// A usual whole day, as a share of the pool.
    static func usualDay(_ pool: Pool, _ content: MenuContent) -> Double? {
        guard let stats = content.stats[pool.id], !stats.usualHours.isEmpty else { return nil }
        return stats.percent(stats.usualHours.reduce(0, +))
    }

}

/// What the pool's use in this window would cost at list prices, with the last two weeks as a
/// small line.
@MainActor
enum SpendBlock {
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        guard let stats = content.stats[pool.id], stats.hasDollarSpend else { return nil }
        return Reading(
            title: "Spend", value: stats.spent.dollars,
            caption: "this window, at list price",
            help: "What this window's use would cost at API list prices. Subscriptions don't charge this, but it shows what your use is worth. The line is the last two weeks."
        )
    }

}

/// Which models this window's use went to: one bar split by model. Wide adds a legend.
@MainActor
enum ModelsBlock {
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        guard let shares = shares(pool, content), let top = shares.first else { return nil }
        return Reading(
            title: "Models", value: top.model, unit: top.part.percent,
            caption: shares.dropFirst().first.map { "then \($0.model) \($0.part.percent)" },
            help: "Which models this window's use went to, by list price: "
                + shares.map { "\($0.model) \($0.part.percent)" }.joined(separator: ", ")
                + ". Heavier models take more of the quota for the same work."
        )
    }

    /// The figure in its look, with a legend of every model under it when asked.
    @ViewBuilder
    static func graphic(_ pool: Pool, _ content: MenuContent, figure: Figure?, legend: Bool) -> some View {
        let shares = shares(pool, content) ?? []
        VStack(alignment: .leading, spacing: 8) {
            if let figure {
                FigureView(figure: figure)
            }
            if legend {
                HStack(spacing: 12) {
                    ForEach(Array(shares.enumerated()), id: \.element.model) { index, share in
                        HStack(spacing: 4) {
                            Circle().fill(Palette.series(index)).frame(width: 6, height: 6)
                            Text(verbatim: share.model).foregroundStyle(.secondary)
                            Text(verbatim: share.part.percent)
                        }
                    }
                }
                .font(.caption)
                .lineLimit(1)
            }
        }
    }

    /// Each model's share of the window's spend, in percent, most first.
    static func shares(_ pool: Pool, _ content: MenuContent) -> [(model: String, part: Double)]? {
        guard let stats = content.stats[pool.id], stats.hasDollarSpend, stats.spent > 0 else { return nil }
        return stats.models.map { ($0.model, $0.dollars / stats.spent * 100) }
    }
}

/// The share of simulated futures in which the pool runs out before it resets.
@MainActor
enum ChanceBlock {
    /// Counting down, it reads the chance the pool lasts instead.
    static func reading(_ pool: Pool, _ content: MenuContent, down: Bool = false) -> Reading? {
        let title = down ? "Lasts" : "Run out chance"
        let help = down
            ? "In how many of hubbar's simulated futures, built from your usual days, this pool lasts until it resets."
            : "In how many of hubbar's simulated futures, built from your usual days, this pool runs out before it resets."
        guard let outlook = content.outlooks[pool.id] else {
            return Reading(title: title, value: "learning", tone: .quiet, help: help)
        }
        let chance = down ? 1 - outlook.runOutChance : outlook.runOutChance
        return Reading(title: title, value: (chance * 100).percent, unit: down ? "likely" : nil, tone: OutlookBlock.tone(outlook), help: help)
    }

}

/// When the pool's room comes back. The bar shows how much of the window has passed.
@MainActor
enum ResetBlock {
    /// Counting down, it reads the time left until the reset, and the graph what is left of the
    /// window.
    static func reading(_ pool: Pool, _ content: MenuContent, down: Bool = false) -> Reading? {
        guard let reset = content.resetsAt(pool) else { return nil }
        let soon = reset.timeIntervalSince(content.now) < 86_400
        if down {
            return Reading(
                title: "Resets in", value: countdown(reset.timeIntervalSince(content.now)),
                caption: content.moment(reset),
                help: "How long until this pool's room comes back. The graph shows how much of the window is left."
            )
        }
        return Reading(
            title: "Resets",
            value: soon ? content.moment(reset) : content.weekday(reset),
            caption: soon ? reset.distance(from: content.now) : "\(content.moment(reset)), \(reset.distance(from: content.now))",
            help: "When this pool's room comes back. The graph shows how much of the window has passed."
        )
    }

    /// "4d 3h", "3h 20m", "20m": the time left in its two largest units.
    static func countdown(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds / 60))
        let (days, hours) = (minutes / 1440, minutes / 60 % 24)
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes % 60)m" }
        return "\(minutes)m"
    }
}
