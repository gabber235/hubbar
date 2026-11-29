import HubbarCore
import SwiftUI

/// Every account on one line, busiest first: whether it is serving now, whose it is and on which
/// plan, and a ring per quota window. Hovering opens the account's pool.
struct AccountsBlock: View {
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListTitle(text: "Accounts")
            ForEach(content.accounts) { account in
                AccountRow(account: account, windows: content.quotas[account.id] ?? [], isBusy: account.id == content.busy, content: content)
                    .modifier(HoverHighlight())
                    .hoverPopUp(for: content.pools.first { $0.accounts.contains(account.id) }, content: content)
            }
        }
    }
}

struct AccountRow: View {
    let account: Account
    let windows: [QuotaWindow]
    let isBusy: Bool
    let content: MenuContent

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isBusy ? Palette.used : Color.secondary.opacity(0.35))
                .frame(width: 6, height: 6)
                .accessibilityLabel(isBusy ? "Serving requests now" : "Idle")
            ProviderMark(provider: account.provider)
                .foregroundStyle(.secondary)
            Text(account.shortName).lineLimit(1)
            if let plan = content.plans[account.id] {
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
                    WindowRing(window: window, now: content.now)
                }
            }
        }
        .font(.callout)
    }
}

/// One quota window as a small ring, with its share, name, and reset in the tooltip.
struct WindowRing: View {
    let window: QuotaWindow
    let now: Date

    var body: some View {
        Ring(value: window.usedPercent / 100, color: window.usedPercent >= 100 ? Palette.out : window.usedPercent >= 80 ? Palette.tight : Palette.used, size: 12, line: 2.5)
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
