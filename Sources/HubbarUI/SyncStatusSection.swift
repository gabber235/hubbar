import Foundation
import HubbarCore
import SwiftUI

/// The connection settings' account of the Usage Keeper sync: how it is doing, when it last
/// worked, when it runs next, and a button to run it now. Goes inside a `Form`.
public struct SyncStatusSection: View {
    let status: SyncStatus
    /// The clock relative times count from; nil follows the real clock, ticking every second.
    let now: Date?
    let syncNow: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    public init(status: SyncStatus, now: Date? = nil, syncNow: @escaping () -> Void) {
        self.status = status
        self.now = now
        self.syncNow = syncNow
    }

    public var body: some View {
        Section("History sync") {
            LabeledContent("Status") {
                if status.syncing {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Syncing…")
                    }
                } else if let failure = status.failure {
                    Label(Self.describe(failure), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.tight)
                        .multilineTextAlignment(.trailing)
                } else if status.lastSuccess != nil {
                    Label("Up to date", systemImage: "checkmark.circle").foregroundStyle(.green)
                } else {
                    Text("Waiting for the first sync").foregroundStyle(.secondary)
                }
            }
            if status.failuresInARow > 0, let failedAt = status.failedAt {
                LabeledContent("Failed") {
                    Text("\(status.failuresInARow) in a row, last at \(time(failedAt))")
                }
            }
            LabeledContent("Last synced") {
                if let last = status.lastSuccess {
                    moment(last)
                } else {
                    Text("Not yet").foregroundStyle(.secondary)
                }
            }
            LabeledContent("Next sync") {
                if status.syncing {
                    Text("Running now")
                } else if let next = status.nextAttempt {
                    moment(next)
                } else {
                    Text("Soon").foregroundStyle(.secondary)
                }
            }
            HStack {
                Text(status.failure == nil ? "Syncs every 5 minutes." : "Retries sooner after a failure, then every 5 minutes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Sync Now", action: syncNow)
                    .disabled(status.syncing)
            }
        }
    }

    /// A time of day with how far it is from now, such as "08:36 (in 5 min)".
    private func moment(_ date: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let relative = RelativeDateTimeFormatter()
            let _ = relative.locale = locale
            let _ = relative.unitsStyle = .short
            Text("\(time(date)) (\(relative.localizedString(for: date, relativeTo: now ?? context.date)))")
                .monospacedDigit()
        }
    }

    private func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
    }

    private static func describe(_ failure: SyncStatus.Failure) -> String {
        switch failure {
        case .refused: "Usage Keeper refused the password."
        case let .other(message): message
        }
    }
}
