import AppKit
import HubbarCore
import SwiftUI

/// The text in the menu bar: the busy account's short name and its main window's use.
public struct MenuBarLabel: View {
    let content: MenuContent

    public init(content: MenuContent) {
        self.content = content
    }

    public var body: some View {
        if let account = content.busyAccount {
            let window = content.quotas[account.id].flatMap(mainWindow)
            Text(window.map { "\(account.shortName) \(Int($0.usedPercent))%" } ?? account.shortName)
                .monospacedDigit()
        } else {
            Image(systemName: "gauge.with.dots.needle.33percent")
        }
    }
}

/// The popover: every account, busiest first, with its quota windows.
public struct MenuView: View {
    let content: MenuContent

    public init(content: MenuContent) {
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch content.connection {
            case .notConfigured:
                Text("Set the hub address and management key in Settings.")
                    .foregroundStyle(.secondary)
            case .connecting where content.accounts.isEmpty:
                ProgressView().frame(maxWidth: .infinity)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            default:
                EmptyView()
            }

            let forecast = content.pools.compactMap { pool in content.outlooks[pool.id].map { (pool, $0) } }
            if !forecast.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(forecast, id: \.0.id) { pool, outlook in
                        PoolOutlookRow(pool: pool, outlook: outlook, now: content.now)
                    }
                }
                Divider()
            }

            ForEach(content.accounts) { account in
                AccountRow(
                    account: account,
                    windows: content.quotas[account.id] ?? [],
                    isBusy: account.id == content.busy,
                    now: content.now
                )
            }

            if let problem = content.historyProblem {
                Label(problem, systemImage: "clock.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Divider()
            HStack {
                SettingsLink { Text("Settings…") }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 320)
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

/// "If the rest goes like usual": when the pool runs out, or how much of it goes unused.
struct PoolOutlookRow: View {
    let pool: Pool
    let outlook: PoolOutlook
    let now: Date

    var body: some View {
        HStack {
            Text(pool.name).font(.headline)
            Spacer()
            if let runsOut = outlook.runsOutAt {
                Text("runs out \(runsOut, format: runsOut.timeIntervalSince(now) < 86_400 ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute())")
                    .foregroundStyle(.orange)
            } else {
                Text("\(Int(spare.rounded()))% to spare")
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
    }

    /// The members' unused room at their resets, as a share of the whole pool.
    private var spare: Double {
        let values = outlook.spareAtReset.values
        return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
}
