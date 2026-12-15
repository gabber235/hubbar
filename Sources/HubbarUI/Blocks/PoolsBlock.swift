import HubbarCore
import SwiftUI

/// Every budget on one line (its first step speaks for the whole budget), and every account no
/// budget names: its name, a small bar or ring of where it stands and is headed, and
/// the answer it is set to: the outlook, or how much is used or left now. Each row opens the
/// pool's pop-up on hover.
struct PoolsBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        let look = block.look(on: .menu)
        let answer = block.choice(.answer, on: .menu) ?? "outlook"
        let windowSelection = block.windowSelection(on: .menu)
        VStack(alignment: .leading, spacing: 0) {
            ListTitle(text: "Budgets")
            ForEach(content.pools.filter(\.leadsItsBudget)) { pool in
                PoolRow(
                    pool: pool,
                    content: content,
                    look: look,
                    answer: answer,
                    windowSelection: windowSelection,
                    hoverPanelID: block.options["hoverPanel"]
                )
            }
        }
    }
}

extension PoolsBlock {
    /// What a pool's row answers: its outlook, or how much is used or left now for the targeted window(s).
    @MainActor
    static func answer(_ pool: Pool, _ content: MenuContent, _ answer: String, window selection: WindowSelection = .primary) -> String {
        let windows = content.windows(for: pool, selection: selection)
        if answer == "outlook", selection == .primary || selection == .weekly {
            return budgetAnswer(pool, content)
        }
        if selection == .all, windows.count > 1, answer == "used" || answer == "left" {
            let down = answer == "left"
            return windows.map { win in
                let pct = down ? 100 - win.usedPercent : win.usedPercent
                return "\(win.length.shortLabel) \(pct.percent)"
            }.joined(separator: " · ")
        }
        let used = content.used(pool, window: selection)
        return switch answer {
        case "used": used.map { "\($0.percent) used" } ?? "unknown"
        case "left": used.map { "\((100 - $0).percent) left" } ?? "unknown"
        default:
            if selection == .short || selection == .tightest, let win = windows.first {
                "\(win.length.shortLabel) \(win.usedPercent.percent) used"
            } else {
                budgetAnswer(pool, content)
            }
        }
    }

    /// The budget's outlook along all its steps: "38% spare", "$12 left", "Runs out Tue".
    @MainActor
    static func budgetAnswer(_ pool: Pool, _ content: MenuContent) -> String {
        let credits = Dictionary(content.credits.compactMap { snapshot in snapshot.remainingDollars.map { (snapshot.sourceID, $0) } }, uniquingKeysWith: { first, _ in first })
        return switch BudgetStanding.of(pool, pools: content.pools, outlooks: content.outlooks, credits: credits) {
        case .learning: "learning"
        case let .spare(percent): "\(percent.percent) spare"
        case let .creditsLeft(dollars): "\(BudgetForecast.dollars(dollars)) left"
        case .creditsPay: "credits pay"
        case let .runsOut(out): "Runs out \(out.timeIntervalSince(content.now) < 86_400 ? content.moment(out) : content.weekday(out))"
        }
    }
}

/// A pool's small shape in a list: its zones as a bar or ring, or its use as cells.
struct PoolShape: View {
    let pool: Pool
    let content: MenuContent
    let look: Look
    var windowSelection: WindowSelection = .primary
    var answer: String = "outlook"

    var body: some View {
        let windows = content.windows(for: pool, selection: windowSelection)
        let down = answer == "left"
        if windowSelection == .all, windows.count > 1 {
            multiWindowShape(windows: windows, down: down)
        } else if windowSelection != .primary && windowSelection != .weekly, let win = windows.first {
            singleWindowShape(window: win, down: down)
        } else {
            switch look {
            case .ring: SegmentRing(segments: OutlookBlock.segments(pool, content), size: 12, line: 2.5)
            case .cells: Cells(value: (content.used(pool) ?? 0) / 100, color: OutlookBlock.tone(content.outlooks[pool.id]).fill, count: 10, cell: CGSize(width: 4, height: 9))
            default: PoolMeter(pool: pool, content: content, height: 5).frame(width: 64)
            }
        }
    }

    @ViewBuilder
    private func singleWindowShape(window: PoolWindow, down: Bool) -> some View {
        let share = (down ? 100 - window.usedPercent : window.usedPercent) / 100
        let color = window.usedPercent >= 100 ? Palette.out : window.usedPercent >= 80 ? Palette.tight : Palette.used
        switch look {
        case .ring: Ring(value: share, color: color, size: 12, line: 2.5)
        case .cells: Cells(value: share, color: color, count: 10, cell: CGSize(width: 4, height: 9))
        default: Meter(value: share, color: color, height: 5).frame(width: 64)
        }
    }

    @ViewBuilder
    private func multiWindowShape(windows: [PoolWindow], down: Bool) -> some View {
        switch look {
        case .ring:
            HStack(spacing: 4) {
                ForEach(windows) { win in
                    let share = (down ? 100 - win.usedPercent : win.usedPercent) / 100
                    let color = win.usedPercent >= 100 ? Palette.out : win.usedPercent >= 80 ? Palette.tight : Palette.used
                    Ring(value: share, color: color, size: 11, line: 2.2)
                        .help("\(win.length.label): \(win.usedPercent.percent) used")
                }
            }
        case .cells:
            VStack(spacing: 2) {
                ForEach(windows) { win in
                    let share = (down ? 100 - win.usedPercent : win.usedPercent) / 100
                    let color = win.usedPercent >= 100 ? Palette.out : win.usedPercent >= 80 ? Palette.tight : Palette.used
                    Cells(value: share, color: color, count: 8, cell: CGSize(width: 4, height: 4))
                        .help("\(win.length.label): \(win.usedPercent.percent) used")
                }
            }
        default:
            VStack(spacing: 3) {
                ForEach(windows) { win in
                    let share = (down ? 100 - win.usedPercent : win.usedPercent) / 100
                    let color = win.usedPercent >= 100 ? Palette.out : win.usedPercent >= 80 ? Palette.tight : Palette.used
                    Meter(value: share, color: color, height: 3.5)
                        .frame(width: 64)
                        .help("\(win.length.label): \(win.usedPercent.percent) used")
                }
            }
        }
    }
}

private struct PoolRow: View {
    let pool: Pool
    let content: MenuContent
    let look: Look
    let answer: String
    let windowSelection: WindowSelection
    var hoverPanelID: String?

    var body: some View {
        let outlook = content.outlooks[pool.id]
        let isOutlookText = answer == "outlook" && (windowSelection == .primary || windowSelection == .weekly)
        let text = PoolsBlock.answer(pool, content, answer, window: windowSelection)
        HStack(spacing: 12) {
            Text(pool.name).lineLimit(1)
            Spacer(minLength: 8)
            PoolShape(pool: pool, content: content, look: look, windowSelection: windowSelection, answer: answer)
            Text(verbatim: text)
                .foregroundStyle(!isOutlookText || outlook == nil || OutlookBlock.tone(outlook) == .plain ? Color.secondary : OutlookBlock.tone(outlook).text)
                .frame(minWidth: 92, alignment: .trailing)
                .lineLimit(1)
                .contentTransition(.numericText())
        }
        .font(.callout)
        .monospacedDigit()
        .modifier(HoverHighlight())
        .hoverPopUp(for: pool, content: content, panelID: hoverPanelID)
    }
}
