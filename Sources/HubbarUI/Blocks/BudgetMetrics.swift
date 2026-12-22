import Foundation
import HubbarCore
import SwiftUI

extension MetricInfo {
    static let budget: [MetricInfo] = [
        .name(Pool.self, "The budget's name. Compact shows its short name.", switches: [.toggle(.reset, "Reset time") { $0.width == .wide }]),

        MetricInfo(.used, "Used", "How much of the window is used now.", symbol: "chart.bar.fill", shapes: [.share, .shareOfTime], look: .bar, counts: ("Used", "Left"), window: .weekly) { (pool: Pool, ask) in
            used(ask.content.windows(for: pool, selection: ask.window), ask) { window in
                "How much of \(pool.name)'s \(window.length.label.lowercased()) window is \(ask.down ? "left" : "used") now."
            }
        },

        // If the rest goes like usual days: when it runs out, or how much is left unused at the
        // reset. Counting down, the usual way, it reads what stays spare; up, what will be used.
        MetricInfo(.outlook, "Outlook", "If the rest goes like usual: room to spare, or when it runs out.", symbol: "binoculars", shapes: [.zones, .course, .status], look: .bar, wide: Look.none, bar: .bar, counts: ("Used by reset", "Spare"), countsDown: true) { (pool: Pool, ask) in
            let content = ask.content
            let outlook = content.outlooks[pool.id]
            let tone = content.tone(pool)
            let graph = outlookGraph(pool, content)
            let help = "If the rest of this window goes like your usual days: how much room is left unused at the reset, or when the budget runs out."
            let row = content.answer(pool)
            guard let outlook else {
                return [Reading(title: pool.name, value: "learning", tone: .quiet, help: help, row: row, headline: .init(value: "Learning", caption: "learning your usual days"), graph: graph)]
            }
            if let out = outlook.runsOutAt {
                let headline = Reading.Headline(value: "Runs out \(content.moment(out))", caption: "\((outlook.runOutChance * 100).percent) likely, if the rest goes like usual days")
                return [Reading(title: pool.name, value: content.soonOrDay(out), caption: headline.value, tone: .out, help: help, row: row, headline: headline, graph: graph)]
            }
            let amount = (ask.down ? outlook.spare : 100 - outlook.spare).percent
            let caption = "\(((1 - outlook.runOutChance) * 100).percent) likely, if the rest goes like usual days"
            return [Reading(
                title: pool.name, value: amount, unit: ask.down ? "spare" : "by reset", caption: caption, tone: tone, help: help,
                row: ask.down ? row : "\(amount) by reset", headline: .init(value: "\(amount) \(ask.down ? "to spare" : "by reset")", caption: caption), graph: graph
            )]
        },

        MetricInfo(.pace, "Pace", "Used now against what usual days would have used by now.", symbol: "speedometer", shapes: [.usual, .gap], look: .bar, rowTitle: "Pace") { (pool: Pool, ask) in
            guard let used = ask.content.used(pool) else { return [] }
            let help = "How much of this window is used, against what your usual days would have used by this point. The bar is now, the tick is usual."
            guard let usual = ask.content.stats[pool.id]?.usualUsed else {
                return [Reading(title: "Pace", value: "learning", tone: .quiet, help: help, graph: .usual(used / 100, usual: nil, color: Palette.used))]
            }
            let gap = used - usual
            let tone: Reading.Tone = gap >= 10 ? .tight : .plain
            return [Reading(
                title: "Pace", value: abs(gap) < 1 ? "on pace" : "\(gap > 0 ? "+" : "−")\(abs(gap).share)",
                caption: "\(used.share) used, usual \(usual.share)", tone: tone, help: help,
                graph: .usual(used / 100, usual: usual / 100, color: tone.fill) + .gap(gap, color: tone.fill)
            )]
        },

        MetricInfo(.perDay, "Can use", "How much a day can take and still use the room up by the reset.", symbol: "calendar.day.timeline.left", shapes: [.usual, .allowance], look: .bar, bar: Look.none) { (pool: Pool, ask) in
            guard let perDay = ask.content.perDay(pool) else { return [] }
            let stats = ask.content.stats[pool.id]
            // A usual whole day, as a share of the pool.
            let usual = stats.flatMap { $0.usualHours.isEmpty ? nil : $0.percent($0.usualHours.reduce(0, +)) }
            let tone: Reading.Tone = usual.map { perDay < $0 ? .tight : .plain } ?? .plain
            let top = max(perDay, usual ?? 0, .leastNonzeroMagnitude) * 1.2
            let daysLeft = ask.content.resetsAt(pool).map { Int(($0.timeIntervalSince(ask.content.now) / 86_400).rounded(.up)) } ?? 1
            return [Reading(
                title: "Can use", value: perDay.share, unit: "a day", barUnit: "/d", caption: usual.map { "usual \($0.share)" }, tone: tone,
                help: "How much each day can use from now on and still use all the room by the reset. The tick is what a usual day uses; more than that means room to push.",
                graph: .usual(perDay / top, usual: usual.map { $0 / top }, color: tone.fill) + .allowance(days: daysLeft, level: perDay / top, usual: usual.map { $0 / top }, color: tone.fill)
            )]
        },

        // A share of the pool once that is known, dollars at list price before.
        MetricInfo(.today, "Today", "Today's use so far against a usual day by this hour.", symbol: "sun.max", shapes: [.day, .usual], look: .line, bar: .bar, rowTitle: "Today") { (pool: Pool, ask) in
            guard let stats = ask.content.stats[pool.id] else { return [] }
            let tone: Reading.Tone = stats.usualToday.map { stats.spentToday > $0 * 2 && stats.spentToday - $0 > 1 ? .tight : .plain } ?? .plain
            let top = max(stats.spentToday, stats.usualToday ?? 0, 0.01) * 1.25
            var calendar = Calendar.current
            calendar.timeZone = ask.content.timeZone
            let hour = ask.content.now.timeIntervalSince(calendar.startOfDay(for: ask.content.now)) / 3600
            return [Reading(
                title: "Today", value: stats.amount(stats.spentToday), caption: stats.usualToday.map { "usual by now \(stats.amount($0))" }, tone: tone,
                help: "Today's use so far, against what a usual day has used by this hour. The soft area is a usual day adding up, the line is today.",
                graph: .day(today: stats.todayHours, usual: stats.usualHours, now: hour, color: tone.fill) + .usual(stats.spentToday / top, usual: stats.usualToday.map { $0 / top }, color: tone.fill)
            )]
        },

        MetricInfo(.days, "Days ahead", "What each day left usually takes, with today so far.", symbol: "calendar", shapes: [.series, .filling], look: .columns, choosesDays: true) { (pool: Pool, ask) in
            guard let outlook = ask.content.outlooks[pool.id], !outlook.days.isEmpty else { return [] }
            let days = outlook.days.prefix(ask.days)
            let names = days.map { ask.content.weekday($0.start) }
            let series = Series(values: days.map(\.usualPercent), done: outlook.usedToday, labels: names, points: zip(names, days).map { .init(title: $0, value: $1.usualPercent.share) })
            return [Reading(
                title: "Days ahead", value: outlook.days.reduce(0) { $0 + $1.usualPercent }.share, unit: "to come",
                help: "What your usual days would still use before the window resets, day by day. Today's solid part is what it has used so far.",
                graph: .series(series) + .filling(used: ask.content.used(pool) ?? 0, days: zip(names, days).map { Piece(label: String($0.prefix(2)), value: $1.usualPercent) }, color: ask.content.tone(pool).fill)
            )]
        },

        MetricInfo(.pastDays, "Past days", "What each of the last two weeks' days used.", symbol: "chart.bar.xaxis", shapes: [.series], look: .columns, choosesDays: true) { (pool: Pool, ask) in
            guard let stats = ask.content.stats[pool.id], !stats.pastDays.isEmpty else { return [] }
            let days = stats.pastDays.suffix(ask.days)
            let amounts = days.map { stats.percent($0.dollars) ?? $0.dollars }
            // The whole days only, leaving out today.
            let average = amounts.dropLast().reduce(0, +) / Double(max(1, amounts.count - 1))
            let points = days.map { Series.Point(title: ask.content.weekday($0.start, .wide), value: stats.amount($0.dollars)) }
            return [Reading(
                title: "Past \(days.count) days", value: stats.label(average), unit: "a day", barUnit: "/d", caption: amounts.last.map { "today \(stats.label($0))" },
                help: "What each day used, today last. The dashed line is the average day. Point at a day to read it.",
                graph: .series(Series(values: amounts, average: average, points: points))
            )]
        },

        MetricInfo(.spend, "Spend", "What this window's use would cost at list prices.", symbol: "dollarsign.circle", shapes: [.amounts], look: .line) { (pool: Pool, ask) in
            guard let stats = ask.content.stats[pool.id], stats.hasDollarSpend else { return [] }
            return [Reading(
                title: "Spend", value: stats.spent.dollars, caption: "this window, at list price",
                help: "What this window's use would cost at API list prices. Subscriptions don't charge this, but it shows what your use is worth. The line is the last two weeks.",
                graph: .amounts(Series(values: stats.pastDays.map(\.dollars), points: stats.pastDays.map { .init(title: ask.content.weekday($0.start, .wide), value: $0.dollars.dollars) }))
            )]
        },

        MetricInfo(.models, "Models", "Which models this window's use went to.", symbol: "cpu", shapes: [.parts], look: .bar, switches: [.toggle(.legend, "Legend") { $0.width == .wide }]) { (pool: Pool, ask) in
            guard let stats = ask.content.stats[pool.id], stats.hasDollarSpend, stats.spent > 0, let top = stats.models.first else { return [] }
            let parts = stats.models.enumerated().map { SegmentBar.Segment(id: $1.model, value: $1.dollars / stats.spent * 100, color: Palette.series($0)) }
            return [Reading(
                title: "Models", value: top.model, unit: parts[0].text, caption: parts.dropFirst().first.map { "then \($0.id) \($0.text)" },
                help: "Which models this window's use went to, by list price: \(parts.map { "\($0.id) \($0.text)" }.joined(separator: ", ")). Heavier models take more of the quota for the same work.",
                graph: .parts(parts), parts: parts
            )]
        },

        MetricInfo(.chance, "Run out chance", "The chance the budget runs out before it resets.", symbol: "dice", shapes: [.chance], look: .bar, bar: .ring, rowTitle: "Chance", counts: ("Runs out", "Lasts")) { (pool: Pool, ask) in
            let title = ask.down ? "Lasts" : "Run out chance"
            let help = "In how many of hubbar's simulated futures, built from your usual days, this budget \(ask.down ? "lasts until" : "runs out before") it resets."
            guard let risk = ask.content.outlooks[pool.id]?.runOutChance else {
                return [Reading(title: title, value: "learning", tone: .quiet, help: help)]
            }
            let shown = ask.down ? 1 - risk : risk
            let tone = ask.content.tone(pool)
            return [Reading(title: title, value: (shown * 100).percent, unit: ask.down ? "likely" : nil, tone: tone, help: help, graph: .chance(shown, risk: risk, color: ask.down ? Palette.used : tone.fill))]
        },

        MetricInfo(.reset, "Resets", "When the budget's room comes back.", symbol: "arrow.counterclockwise", shapes: [.time], look: .bar, bar: .timer, rowTitle: "Resets", counts: ("Time", "Countdown"), window: .weekly) { (pool: Pool, ask) in
            let content = ask.content
            return ask.content.windows(for: pool, selection: ask.window).compactMap { window in
                guard let reset = window.resetsAt else { return nil }
                let name = window.length.label.lowercased()
                let tag = ask.window == .weekly || ask.window == .primary ? "" : "\(window.length.shortLabel) "
                let soon = reset.timeIntervalSince(content.now) < 86_400
                let days = max(1, Int((Double(window.length.seconds) / 86_400).rounded()))
                var reading = ask.down
                    ? Reading(title: "\(tag)Resets in", value: countdown(reset.timeIntervalSince(content.now)), caption: content.moment(reset), help: "How long until this \(name) window resets. The graph shows how much of the window is left.")
                    : Reading(title: "\(tag)Resets", value: content.soonOrDay(reset), caption: soon ? reset.distance(from: content.now) : "\(content.moment(reset)), \(reset.distance(from: content.now))", help: "When this \(name) window resets. The graph shows how much of the window has passed.")
                reading.window = window.length
                reading.graph = window.progress(at: content.now).map { .time(passed: $0, days: days, down: ask.down) } ?? Graph()
                return reading
            }
        },
    ]

    static let account: [MetricInfo] = [
        .name(Account.self, "The account's name."),

        MetricInfo(.provider, "Provider", "Whose account it is.", symbol: "person.crop.circle", shapes: [.mark], look: .symbol, place: .lead) { (account: Account, _) in
            [Reading(title: "Provider", value: account.provider.displayName, help: account.provider.displayName, graph: .mark(account.provider))]
        },

        MetricInfo(.plan, "Plan", "The plan the account is on, where its provider says it.", symbol: "tag", place: .badge) { (account: Account, ask) in
            ask.content.plans[account.id].map { [Reading(title: "Plan", value: $0, help: "\(account.shortName) is on \($0).")] } ?? []
        },

        MetricInfo(.used, "Used", "How much of each of the account's quota windows is used now.", symbol: "chart.bar.fill", shapes: [.share, .shareOfTime], look: .bar, bar: .ring, counts: ("Used", "Left"), window: .all) { (account: Account, ask) in
            let windows = ask.window.resolve(from: ask.content.quotas[account.id] ?? []).map { PoolWindow(length: $0.length, usedPercent: $0.usedPercent, resetsAt: $0.resetsAt) }
            return used(windows, ask) { window in
                let reset = window.resetsAt.map { "Resets \($0.distance(from: ask.content.now))." } ?? "Starts with the next request."
                return "\(window.length.label) window: \(window.usedPercent.percent) used. \(reset)"
            }
        },
    ]

    /// How much of each window is used, or left when counting down.
    private static func used(_ windows: [PoolWindow], _ ask: Ask, help: (PoolWindow) -> String) -> [Reading] {
        windows.map { window in
            let tone: Reading.Tone = window.usedPercent >= 100 ? .out : window.usedPercent >= 80 ? .tight : .plain
            let percent = ask.down ? 100 - window.usedPercent : window.usedPercent
            let word = ask.down ? "left" : "used"
            let tag = ask.window == .short || ask.window == .tightest ? "\(window.length.shortLabel) " : ""
            let passed = window.progress(at: ask.content.now).map { ask.down ? 1 - $0 : $0 }
            return Reading(
                title: tag.isEmpty ? word.capitalized : tag + word, value: percent.percent, unit: word,
                caption: window.resetsAt.map { "resets \(ask.content.moment($0))" }, tone: tone, help: help(window),
                row: "\(tag)\(percent.percent) \(word)", window: window.length,
                graph: .share(percent / 100, color: tone.fill) + .shareOfTime(percent / 100, passed: passed, color: tone.fill)
            )
        }
    }

    private static func outlookGraph(_ pool: Pool, _ content: MenuContent) -> Graph {
        let outlook = content.outlooks[pool.id]
        let tone = content.tone(pool)
        let used = content.used(pool) ?? 0
        let headed = outlook.map { $0.runsOutAt != nil ? 100 : 100 - $0.spare } ?? used
        let symbol = switch tone {
        case .quiet: "gauge.with.dots.needle.0percent"
        case .plain: "gauge.with.dots.needle.33percent"
        case .tight: "gauge.with.dots.needle.67percent"
        case .out: "gauge.with.dots.needle.100percent"
        }
        let graph = Graph.zones(used: used, headed: headed, tone: tone) + .status(tone, symbol: symbol)
        guard let now = content.windowProgress(pool), let length = content.windowLength(pool) else { return graph }
        let labels = TimelineLabels(
            end: content.resetsAt(pool).map { "resets \(content.weekday($0))" } ?? "reset",
            outcome: outlook.flatMap { $0.runsOutAt == nil ? "\($0.spare.percent) spare" : nil },
            out: outlook?.runsOutAt.map { "runs out \(content.moment($0))" }
        )
        let out = outlook?.runsOutAt.map { now + $0.timeIntervalSince(content.now) / length }
        return graph + .course(now: now, used: used, headed: headed, out: out, labels: labels, color: tone.fill)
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

extension MenuContent {
    /// How a pool's outlook looks: plain when there is room, tight when running out is a real
    /// chance, out when it runs out.
    func tone(_ pool: Pool) -> Reading.Tone {
        guard let outlook = outlooks[pool.id] else { return .quiet }
        if outlook.runsOutAt != nil { return .out }
        return outlook.runOutChance >= 0.2 ? .tight : .plain
    }

    /// A budget's outlook along all its steps, in a few words: "38% spare", "$12 left", "Runs out Tue".
    func answer(_ pool: Pool) -> String {
        let balances = Dictionary(credits.compactMap { credit in credit.remainingDollars.map { (credit.sourceID, $0) } }) { first, _ in first }
        return switch BudgetStanding.of(pool, pools: pools, outlooks: outlooks, credits: balances) {
        case .learning: "learning"
        case let .spare(percent): "\(percent.percent) spare"
        case let .creditsLeft(dollars): "\(BudgetForecast.dollars(dollars)) left"
        case .creditsPay: "credits pay"
        case let .runsOut(out): "Runs out \(soonOrDay(out))"
        }
    }

    /// The clock within a day of now, the day's name further out.
    func soonOrDay(_ date: Date) -> String {
        date.timeIntervalSince(now) < 86_400 ? moment(date) : weekday(date)
    }
}

private extension PoolStats {
    /// Dollars as a share of the pool once that is known.
    func amount(_ dollars: Double) -> String { label(percent(dollars) ?? dollars) }

    /// An amount that already is a share, unless only dollars are known.
    func label(_ value: Double) -> String {
        hasDollarSpend && dollarsPerPercent == nil ? value.dollars : value.share
    }
}

/// A pool as a bar in three zones: used now (solid), what usual days add before the reset (soft),
/// and what stays spare (empty). A pool that runs out fills to the end in its warning color.
struct PoolMeter: View {
    let pool: Pool
    let content: MenuContent
    var height: CGFloat = 6

    var body: some View {
        let used = content.used(pool) ?? 0
        let headed = content.outlooks[pool.id].map { $0.runsOutAt != nil ? 100 : 100 - $0.spare } ?? used
        SegmentBar(segments: Graph.zoneSegments(used: used, headed: headed, tone: content.tone(pool)), height: height)
    }
}
