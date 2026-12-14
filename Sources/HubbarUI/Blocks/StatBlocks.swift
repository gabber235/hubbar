import HubbarCore
import SwiftUI

// The blocks that are one number with a small graph. Each says what it reads (`reading`) and what
// its graph shows (`figure`), which any look the block offers can draw, in the menu and the menu
// bar alike.

/// How much of the pool's window (or all of its limit windows) is used now.
@MainActor
enum UsedBlock {
    /// Counting down, it reads what is left instead.
    static func reading(_ pool: Pool, _ content: MenuContent, down: Bool = false, window selection: WindowSelection = .primary) -> Reading? {
        guard let target = content.window(for: pool, selection: selection) else { return nil }
        return reading(for: target, pool: pool, content: content, down: down, showWindowTag: selection == .short || selection == .tightest)
    }

    static func reading(for window: PoolWindow, pool: Pool, content: MenuContent, down: Bool = false, showWindowTag: Bool = false) -> Reading {
        let baseTitle = down ? "Left" : "Used"
        let title = showWindowTag ? "\(window.length.shortLabel) \(baseTitle.lowercased())" : baseTitle
        let value = (down ? 100 - window.usedPercent : window.usedPercent).percent
        let tone: Reading.Tone = window.usedPercent >= 100 ? .out : window.usedPercent >= 80 ? .tight : .plain
        return Reading(
            title: title,
            value: value,
            unit: down ? "left" : "used",
            barUnit: nil,
            caption: window.resetsAt.map { "resets \(content.moment($0))" },
            tone: tone,
            help: down
                ? "How much of \(pool.name)'s \(window.length.label.lowercased()) window is left now."
                : "How much of \(pool.name)'s \(window.length.label.lowercased()) window is used now."
        )
    }

    static func figure(for window: PoolWindow, look: Look, down: Bool, now: Date) -> Figure? {
        let share = (down ? 100 - window.usedPercent : window.usedPercent) / 100
        let color = window.usedPercent >= 100 ? Palette.out : window.usedPercent >= 80 ? Palette.tight : Palette.used
        return switch look {
        case .bar: .bar(share, color: color)
        case .ring: .ring(share, color: color)
        case .battery: .battery(share, color: color)
        case .cells: .cells(share, color: color)
        case .againstTime: .bar(share, tick: window.progress(at: now).map { down ? 1 - $0 : $0 }, color: color)
        default: nil
        }
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject) {
                let down = block.countsDown(on: .menu)
                let look = block.look(on: .menu)
                let selection = block.windowSelection(on: .menu)
                let windows = content.windows(for: pool, selection: selection)

                if selection == .all, windows.count > 1 {
                    multiWindowView(pool: pool, windows: windows, look: look, down: down)
                } else if let single = windows.first {
                    let reading = UsedBlock.reading(
                        for: single,
                        pool: pool,
                        content: content,
                        down: down,
                        showWindowTag: selection == .short || selection == .tightest
                    )
                    StatView(reading: reading, width: block.width) {
                        if let fig = UsedBlock.figure(for: single, look: look, down: down, now: content.now) {
                            FigureView(figure: fig, height: block.width == .wide ? 40 : 28)
                        }
                    }
                }
            }
        }

        private func multiWindowView(pool: Pool, windows: [PoolWindow], look: Look, down: Bool) -> some SwiftUI.View {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(windows) { window in
                    let value = (down ? 100 - window.usedPercent : window.usedPercent).percent
                    let tone: Reading.Tone = window.usedPercent >= 100 ? .out : window.usedPercent >= 80 ? .tight : .plain
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(window.length.label)
                                .font(block.width == .wide ? .callout : .caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            if block.width == .wide, let reset = window.resetsAt {
                                Text("resets \(content.moment(reset))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text(verbatim: value)
                                    .font(.system(size: block.width == .compact ? 13 : 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(tone.text)
                                    .contentTransition(.numericText())
                                if block.width != .compact {
                                    Text(down ? "left" : "used")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        if block.width != .compact,
                           let fig = UsedBlock.figure(for: window, look: look, down: down, now: content.now) {
                            FigureView(figure: fig, small: look == .ring || look == .battery, height: 22)
                        }
                    }
                    .help(UsedBlock.reading(for: window, pool: pool, content: content, down: down).help)
                }
            }
            .fontDesign(.rounded)
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
            ? "In how many of hubbar's simulated futures, built from your usual days, this budget lasts until it resets."
            : "In how many of hubbar's simulated futures, built from your usual days, this budget runs out before it resets."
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
    static func reading(_ pool: Pool, _ content: MenuContent, down: Bool = false, window selection: WindowSelection = .primary) -> Reading? {
        guard let target = content.window(for: pool, selection: selection), let reset = target.resetsAt else { return nil }
        return reading(for: target, reset: reset, content: content, down: down, showWindowTag: selection == .short || selection == .tightest)
    }

    static func reading(for window: PoolWindow, reset: Date, content: MenuContent, down: Bool = false, showWindowTag: Bool = false) -> Reading {
        let soon = reset.timeIntervalSince(content.now) < 86_400
        let prefix = showWindowTag ? "\(window.length.shortLabel) " : ""
        if down {
            return Reading(
                title: "\(prefix)Resets in", value: countdown(reset.timeIntervalSince(content.now)),
                caption: content.moment(reset),
                help: "How long until this \(window.length.label.lowercased()) window resets. The graph shows how much of the window is left."
            )
        }
        return Reading(
            title: "\(prefix)Resets",
            value: soon ? content.moment(reset) : content.weekday(reset),
            caption: soon ? reset.distance(from: content.now) : "\(content.moment(reset)), \(reset.distance(from: content.now))",
            help: "When this \(window.length.label.lowercased()) window resets. The graph shows how much of the window has passed."
        )
    }

    static func figure(for window: PoolWindow, look: Look, down: Bool, now: Date) -> Figure? {
        guard let progress = window.progress(at: now) else { return nil }
        let days = max(1, Int((Double(window.length.seconds) / 86_400).rounded()))
        return switch look {
        case .bar: .bar(down ? 1 - progress : progress, color: Color.secondary.opacity(0.6))
        case .timer: .timer(1 - progress)
        case .strip: .strip(days: days, today: min(days - 1, Int(progress * Double(days))))
        default: nil
        }
    }

    struct View: SwiftUI.View {
        let block: Block
        let content: MenuContent

        var body: some SwiftUI.View {
            if let pool = content.pool(block.subject) {
                let down = block.countsDown(on: .menu)
                let look = block.look(on: .menu)
                let selection = block.windowSelection(on: .menu)
                let active = content.windows(for: pool, selection: selection).filter { $0.resetsAt != nil }

                if selection == .all, active.count > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(active) { window in
                            if let reset = window.resetsAt {
                                let reading = ResetBlock.reading(for: window, reset: reset, content: content, down: down, showWindowTag: true)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Text(window.length.label)
                                            .font(block.width == .wide ? .callout : .caption)
                                            .foregroundStyle(.secondary)
                                        Spacer(minLength: 6)
                                        Text(verbatim: reading.value)
                                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                                            .contentTransition(.numericText())
                                    }
                                    if block.width != .compact, let fig = ResetBlock.figure(for: window, look: look, down: down, now: content.now) {
                                        FigureView(figure: fig, small: look == .timer, height: 18)
                                    }
                                }
                                .help(reading.help)
                            }
                        }
                    }
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else if let single = active.first, let reset = single.resetsAt {
                    let reading = ResetBlock.reading(
                        for: single,
                        reset: reset,
                        content: content,
                        down: down,
                        showWindowTag: selection == .short || selection == .tightest
                    )
                    StatView(reading: reading, width: block.width) {
                        if let fig = ResetBlock.figure(for: single, look: look, down: down, now: content.now) {
                            FigureView(figure: fig, height: block.width == .wide ? 40 : 28)
                        }
                    }
                }
            }
        }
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
