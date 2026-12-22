import HubbarCore
import SwiftUI

extension MenuContent {
    /// The alerts that are on now, by this content's forecasts and machines.
    func alerts(budgets: [Config.Budget]) -> [StudioAlert] {
        AlertWatch.current(budgets: budgets, outlooks: outlooks, sources: sources, machines: machines, now: now)
    }
}

/// The small "alert" mark beside a box's name while its alert is on.
struct AlertBadge: View {
    let alert: StudioAlert

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(Palette.tight).frame(width: 6, height: 6)
            Text("alert")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Palette.tight)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Palette.tight.opacity(0.14), in: Capsule())
        .help(alert.title)
    }
}

/// The live bar's word on what is on alert: the first alert, and how many more. Clicking it goes
/// to the box it is about.
struct StudioAlertLine: View {
    let alerts: [StudioAlert]
    let open: (StudioAlert) -> Void

    var body: some View {
        if let first = alerts.first {
            Button {
                open(first)
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(Palette.tight).frame(width: 7, height: 7)
                    Text(words(first))
                        .lineLimit(1)
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(Palette.tight)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Palette.tight.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(first.detail)
            .accessibilityIdentifier("live-alert")
        }
    }

    private func words(_ first: StudioAlert) -> String {
        let more = alerts.count - 1
        let count = alerts.count == 1 ? "1 alert on" : "\(alerts.count) alerts on"
        return more == 0 ? "\(count): \(first.title)" : "\(count): \(first.title), and \(more) more"
    }
}

extension StudioAlert {
    /// The box on the canvas this alert is about.
    var target: StudioSelection {
        switch subject {
        case let .budget(id): .pool(id)
        case let .machine(id): .source(id)
        }
    }
}
