import HubbarCore
import SwiftUI

// The blocks that are one number with a small graph. Each says what it reads (`reading`), draws
// its graph in the menu (`graphic`), and its shape in the menu bar (`mark`).

/// How much of the pool's window is used now.
@MainActor
enum UsedBlock {
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        guard let used = content.used(pool) else { return nil }
        return Reading(
            title: "Used", value: used.percent, unit: "used", barUnit: nil,
            caption: content.resetsAt(pool).map { "resets \(content.moment($0))" },
            help: "How much of \(pool.name)'s window is used now."
        )
    }

    static func graphic(_ pool: Pool, _ content: MenuContent) -> some View {
        Meter(value: (content.used(pool) ?? 0) / 100)
    }

    static func mark(_ pool: Pool, _ content: MenuContent) -> some View {
        Meter(value: (content.used(pool) ?? 0) / 100, height: 5).frame(width: 24)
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

    static func graphic(_ pool: Pool, _ content: MenuContent) -> some View {
        Meter(value: (content.used(pool) ?? 0) / 100, tick: content.stats[pool.id]?.usualUsed.map { $0 / 100 }, color: color(pool, content))
    }

    static func mark(_ pool: Pool, _ content: MenuContent) -> some View {
        Meter(value: (content.used(pool) ?? 0) / 100, tick: content.stats[pool.id]?.usualUsed.map { $0 / 100 }, color: color(pool, content), height: 5)
            .frame(width: 24)
    }

    private static func color(_ pool: Pool, _ content: MenuContent) -> Color {
        (reading(pool, content)?.tone ?? .plain).fill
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

    @ViewBuilder
    static func graphic(_ pool: Pool, _ content: MenuContent) -> some View {
        if let perDay = content.perDay(pool) {
            let usual = usualDay(pool, content)
            let top = max(perDay, usual ?? 0) * 1.2
            Meter(value: perDay / top, tick: usual.map { $0 / top }, color: (reading(pool, content)?.tone ?? .plain).fill)
        }
    }
}

/// What the pool's use in this window would cost at list prices, with the last two weeks as a
/// small line.
@MainActor
enum SpendBlock {
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        guard let stats = content.stats[pool.id] else { return nil }
        return Reading(
            title: "Spend", value: stats.spent.dollars,
            caption: "this window, at list price",
            help: "What this window's use would cost at API list prices. Subscriptions don't charge this, but it shows what your use is worth. The line is the last two weeks."
        )
    }

    static func graphic(_ pool: Pool, _ content: MenuContent, wide: Bool) -> some View {
        Sparkline(values: content.stats[pool.id]?.pastDays.map(\.dollars) ?? [])
            .frame(height: wide ? 40 : 24)
    }

    static func mark(_ pool: Pool, _ content: MenuContent) -> some View {
        Sparkline(values: content.stats[pool.id]?.pastDays.suffix(7).map(\.dollars) ?? [], line: 1.2)
            .frame(width: 22, height: 12)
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

    @ViewBuilder
    static func graphic(_ pool: Pool, _ content: MenuContent, wide: Bool) -> some View {
        let shares = shares(pool, content) ?? []
        VStack(alignment: .leading, spacing: 8) {
            bar(shares, height: 6)
            if wide {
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

    static func mark(_ pool: Pool, _ content: MenuContent) -> some View {
        bar(shares(pool, content) ?? [], height: 5).frame(width: 24)
    }

    private static func bar(_ shares: [(model: String, part: Double)], height: CGFloat) -> some View {
        SegmentBar(segments: shares.enumerated().map { index, share in
            .init(id: share.model, value: share.part, color: Palette.series(index))
        }, height: height)
    }

    /// Each model's share of the window's spend, in percent, most first.
    static func shares(_ pool: Pool, _ content: MenuContent) -> [(model: String, part: Double)]? {
        guard let stats = content.stats[pool.id], stats.spent > 0 else { return nil }
        return stats.models.map { ($0.model, $0.dollars / stats.spent * 100) }
    }
}

/// The share of simulated futures in which the pool runs out before it resets.
@MainActor
enum ChanceBlock {
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        let help = "In how many of hubbar's simulated futures, built from your usual days, this pool runs out before it resets."
        guard let outlook = content.outlooks[pool.id] else {
            return Reading(title: "Run out chance", value: "learning", tone: .quiet, help: help)
        }
        return Reading(title: "Run out chance", value: (outlook.runOutChance * 100).percent, tone: OutlookBlock.tone(outlook), help: help)
    }

    static func graphic(_ pool: Pool, _ content: MenuContent) -> some View {
        Meter(value: content.outlooks[pool.id]?.runOutChance ?? 0, color: (reading(pool, content)?.tone ?? .plain).fill)
    }

    static func mark(_ pool: Pool, _ content: MenuContent) -> some View {
        Ring(value: content.outlooks[pool.id]?.runOutChance ?? 0, color: (reading(pool, content)?.tone ?? .plain).fill, size: 11, line: 2)
    }
}

/// When the pool's room comes back. The bar shows how much of the window has passed.
@MainActor
enum ResetBlock {
    static func reading(_ pool: Pool, _ content: MenuContent) -> Reading? {
        guard let reset = content.resetsAt(pool) else { return nil }
        let soon = reset.timeIntervalSince(content.now) < 86_400
        return Reading(
            title: "Resets",
            value: soon ? content.moment(reset) : content.weekday(reset),
            caption: soon ? reset.distance(from: content.now) : "\(content.moment(reset)), \(reset.distance(from: content.now))",
            help: "When this pool's room comes back. The bar shows how much of the window has passed."
        )
    }

    static func graphic(_ pool: Pool, _ content: MenuContent) -> some View {
        Meter(value: content.windowProgress(pool) ?? 0, color: Color.secondary.opacity(0.6))
    }

    static func mark(_ pool: Pool, _ content: MenuContent) -> some View {
        Ring(value: content.windowProgress(pool) ?? 0, color: .secondary, size: 11, line: 2)
    }
}
