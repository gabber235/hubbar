import HubbarCore
import SwiftUI

/// Every account on one line, busiest first: whether it is serving now, and a ring per quota
/// window. Details sit in the tooltip; hovering opens the account's pool.
struct AccountsBlock: View {
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(content.accounts) { account in
                AccountRow(account: account, windows: content.quotas[account.id] ?? [], isBusy: account.id == content.busy, now: content.now)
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
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isBusy ? Palette.used : Color.secondary.opacity(0.35))
                .frame(width: 7, height: 7)
                .help(isBusy ? "Serving requests now" : "Idle")
            VStack(alignment: .leading, spacing: 0) {
                Text(account.shortName).font(.callout.weight(.medium))
                if case let .unavailable(until) = account.status {
                    Group {
                        if let until { Text("cooling down until \(until, format: .dateTime.hour().minute())") } else { Text("unavailable") }
                    }
                    .font(.caption2)
                    .foregroundStyle(Palette.tight)
                } else {
                    Text(account.provider.displayName).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            ForEach(windows, id: \.length) { window in
                WindowRing(window: window, now: now)
            }
        }
        .fontDesign(.rounded)
    }
}

/// One quota window as a ring with its share and name, and the reset in the tooltip.
struct WindowRing: View {
    let window: QuotaWindow
    let now: Date

    var body: some View {
        HStack(spacing: 5) {
            Ring(value: window.usedPercent / 100, color: window.usedPercent >= 100 ? Palette.out : window.usedPercent >= 80 ? Palette.tight : Palette.used, size: 18)
            VStack(alignment: .leading, spacing: -1) {
                Text(verbatim: window.usedPercent.percent).font(.caption.weight(.semibold)).monospacedDigit()
                Text(verbatim: short).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(minWidth: 30, alignment: .leading)
        }
        .help(help)
    }

    private var short: String {
        switch window.length {
        case .fiveHours: "5h"
        case .weekly: "week"
        case let .other(seconds): "\(seconds / 86_400)d"
        }
    }

    private var help: String {
        let reset = window.resetsAt.map { " Resets \($0.distance(from: now))." } ?? " Starts with the next request."
        return "\(short == "5h" ? "5 hour" : short == "week" ? "Weekly" : "\(short)") window: \(window.usedPercent.percent) used.\(reset)"
    }
}
