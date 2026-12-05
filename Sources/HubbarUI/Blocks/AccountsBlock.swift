import HubbarCore
import SwiftUI

/// Every account on one line, busiest first: whether it is serving now, whose it is and on which
/// plan, and a ring per quota window. Hovering opens the account's pool.
struct AccountsBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListTitle(text: "Accounts")
            ForEach(content.accounts) { account in
                AccountRow(account: account, windows: content.quotas[account.id] ?? [], isBusy: account.id == content.busy, content: content, look: block.look(on: .menu), plan: block.isOn(.plan, on: .menu), mark: block.isOn(.mark, on: .menu))
                    .modifier(HoverHighlight())
                    .hoverPopUp(for: content.pools.first { $0.accounts.contains(account.id) }, content: content, panelID: block.options["hoverPanel"])
            }
        }
    }
}

struct AccountRow: View {
    let account: Account
    let windows: [QuotaWindow]
    let isBusy: Bool
    let content: MenuContent
    var look: Look = .ring
    var plan = true
    var mark = true

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isBusy ? Palette.used : Color.secondary.opacity(0.35))
                .frame(width: 6, height: 6)
                .accessibilityLabel(isBusy ? "Serving requests now" : "Idle")
            if mark {
                ProviderMark(provider: account.provider)
                    .foregroundStyle(.secondary)
            }
            Text(account.shortName).lineLimit(1)
            if plan, let plan = content.plans[account.id] {
                Text(verbatim: plan)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                    .lineLimit(1)
                    .fixedSize()
            }
            if case let .unavailable(until) = account.status {
                Text(verbatim: until.map { "back at \(content.moment($0))" } ?? "unavailable")
                    .font(.caption)
                    .foregroundStyle(Palette.tight)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                ForEach(windows, id: \.length) { window in
                    WindowRing(window: window, now: content.now, look: look)
                }
            }
        }
        .font(.callout)
    }
}

/// One quota window as a small ring, a short bar, or its share in numbers, with its name and
/// reset in the tooltip.
struct WindowRing: View {
    let window: QuotaWindow
    let now: Date
    var look: Look = .ring

    var body: some View {
        let color = window.usedPercent >= 100 ? Palette.out : window.usedPercent >= 80 ? Palette.tight : Palette.used
        Group {
            switch look {
            case .bar: Meter(value: window.usedPercent / 100, color: color, height: 5).frame(width: 28)
            // A battery reads as what is left, so it holds the room still free.
            case .battery: Battery(value: 1 - window.usedPercent / 100, color: color, size: CGSize(width: 22, height: 11))
            case .numbers:
                Text(verbatim: window.usedPercent.percent)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(window.usedPercent >= 80 ? color : Color.secondary)
            default: Ring(value: window.usedPercent / 100, color: color, size: 12, line: 2.5)
            }
        }
        .help(help)
        .accessibilityLabel(help)
    }

    private var name: String {
        switch window.length {
        case .fiveHours: "5 hour"
        case .weekly: "Weekly"
        case let .other(seconds): "\(seconds / 86_400) day"
        }
    }

    private var help: String {
        let reset = window.resetsAt.map { " Resets \($0.distance(from: now))." } ?? " Starts with the next request."
        return "\(name) window: \(window.usedPercent.percent) used.\(reset)"
    }
}
