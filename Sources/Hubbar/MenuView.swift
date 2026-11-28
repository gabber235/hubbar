import HubbarCore
import SwiftUI

/// The popover: every account, busiest first, with its quota windows.
struct MenuView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.connection {
            case .notConfigured:
                Text("Set the hub address and management key in Settings.")
                    .foregroundStyle(.secondary)
            case .connecting where model.activity.ordered.isEmpty:
                ProgressView().frame(maxWidth: .infinity)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            default:
                EmptyView()
            }

            ForEach(model.activity.ordered) { account in
                AccountRow(
                    account: account,
                    windows: model.quotas[account.id] ?? [],
                    isBusy: account.id == model.activity.busy
                )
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
                    Text(until.map { "until \($0.formatted(date: .omitted, time: .shortened))" } ?? "unavailable")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            ForEach(windows, id: \.length) { window in
                WindowBar(window: window)
            }
        }
        .opacity(isBusy ? 1 : 0.75)
    }
}

struct WindowBar: View {
    let window: QuotaWindow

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
                Text("resets \(reset.formatted(.relative(presentation: .named)))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var title: String {
        switch window.length {
        case .fiveHours: "5 hours"
        case .weekly: "Week"
        case let .other(seconds): "\(seconds / 86_400) days"
        }
    }
}
