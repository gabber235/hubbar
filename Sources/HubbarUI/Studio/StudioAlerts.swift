import HubbarCore
import SwiftUI

extension MenuContent {
    /// The alerts that are on now, by this content's forecasts and machines.
    func alerts(budgets: [Config.Budget]) -> [StudioAlert] {
        AlertWatch.current(budgets: budgets, outlooks: outlooks, sources: sources, machines: machines, now: now)
    }
}

/// The bell beside a box's name while its alert is on.
struct AlertBadge: View {
    let alert: StudioAlert

    var body: some View {
        Image(systemName: "bell.fill")
            .font(Scale.small.weight(.semibold))
            .foregroundStyle(Palette.tightText)
            .frame(width: 22, height: 22)
            .background(Palette.tight.opacity(0.18), in: Circle())
            .help(alert.title)
            .accessibilityLabel("On alert: \(alert.title)")
    }
}

/// The live bar's word on what is on alert: the first alert, and how many more. Clicking it goes
/// to the box it is about.
struct StudioAlertLine: View {
    let alerts: [StudioAlert]
    let open: (StudioAlert) -> Void

    var body: some View {
        if let first = alerts.first {
            LiveNotice(symbol: "bell.fill", text: first.title, more: alerts.count - 1, tone: .tight) { open(first) }
                .help(first.detail)
                .accessibilityIdentifier("live-alert")
        }
    }
}

/// Something the live bar has to say, as a button that goes to the box it is about.
struct LiveNotice: View {
    let symbol: String
    let text: String
    /// How many more there are of its kind.
    let more: Int
    let tone: Reading.Tone
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(Scale.small)
                Text(text).lineLimit(1).truncationMode(.middle)
                if more > 0 { Text("+\(more)").fontWeight(.semibold).accessibilityLabel("and \(more) more") }
            }
            .font(Scale.body.weight(.medium))
            .foregroundStyle(tone.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tone.fill.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
