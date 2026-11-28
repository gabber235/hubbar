import HubbarCore
import SwiftUI

/// Every account with its quota windows, busiest first.
struct AccountsBlock: View {
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(content.accounts) { account in
                AccountRow(
                    account: account,
                    windows: content.quotas[account.id] ?? [],
                    isBusy: account.id == content.busy,
                    now: content.now
                )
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isBusy ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 7, height: 7)
                Text(account.shortName).font(.headline)
                Text(account.provider.displayName).foregroundStyle(.secondary)
                Spacer()
                if case let .unavailable(until) = account.status {
                    Group {
                        if let until { Text("until \(until, format: .dateTime.hour().minute())") } else { Text("unavailable") }
                    }
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            ForEach(windows, id: \.length) { window in
                WindowBar(window: window, now: now)
            }
        }
        .opacity(isBusy ? 1 : 0.75)
    }
}

struct WindowBar: View {
    let window: QuotaWindow
    let now: Date
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(window.usedPercent))%").font(.caption).monospacedDigit()
            }
            ProgressView(value: min(window.usedPercent, 100), total: 100)
                .progressViewStyle(.linear)
            if let reset = window.resetsAt {
                Text("resets \(relative(reset))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }

    private var title: String {
        switch window.length {
        case .fiveHours: "5 hours"
        case .weekly: "Week"
        case let .other(seconds): "\(seconds / 86_400) days"
        }
    }
}
