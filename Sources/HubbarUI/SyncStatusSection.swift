import Foundation
import HubbarCore
import SwiftUI

/// The connection settings' account of the usage history: how the Usage Keeper sync is doing, when
/// it last worked and runs next, any trouble storing history on this Mac, and a button to sync now.
/// Goes inside a `Form`.
public struct SyncStatusSection: View {
    let status: SyncStatus
    /// A failure to store or import history on this Mac, apart from the sync.
    let localProblem: String?
    /// The clock relative times count from; nil follows the real clock, ticking every second.
    let now: Date?
    let syncNow: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    public init(status: SyncStatus, localProblem: String? = nil, now: Date? = nil, syncNow: @escaping () -> Void) {
        self.status = status
        self.localProblem = localProblem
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
                } else if let streak = status.streak {
                    warning(streak.failure.message)
                } else if status.lastSuccess != nil {
                    Label("Up to date", systemImage: "checkmark.circle").foregroundStyle(.green)
                } else {
                    Text("Waiting for the first sync").foregroundStyle(.secondary)
                }
            }
            if let streak = status.streak {
                LabeledContent("Failed") {
                    Text("\(streak.count) in a row, last at \(Self.time(streak.lastAt, locale: locale, timeZone: timeZone))")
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
                switch status.phase {
                case .syncing: Text("Running now")
                case let .waiting(until): moment(until)
                case .pending: Text("Soon").foregroundStyle(.secondary)
                }
            }
            if let localProblem {
                LabeledContent("On this Mac") { warning(localProblem) }
            }
            HStack {
                Text(Self.pace(status))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Sync Now", action: syncNow)
                    .disabled(status.syncing)
            }
        }
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .foregroundStyle(Palette.tight)
            .multilineTextAlignment(.trailing)
    }

    /// A time of day with how far it is from now, ticking with the clock.
    private func moment(_ date: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(Self.moment(date, now: now ?? context.date, locale: locale, timeZone: timeZone))
                .monospacedDigit()
        }
    }

    /// Such as "08:36 (in 5 min.)".
    static func moment(_ date: Date, now: Date, locale: Locale, timeZone: TimeZone) -> String {
        let relative = RelativeDateTimeFormatter()
        relative.locale = locale
        relative.unitsStyle = .short
        return "\(time(date, locale: locale, timeZone: timeZone)) (\(relative.localizedString(for: date, relativeTo: now)))"
    }

    static func time(_ date: Date, locale: Locale, timeZone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
    }

    /// How often it syncs, as the line beside the button says it.
    static func pace(_ status: SyncStatus) -> String {
        let every = "every \(Int(SyncStatus.interval / 60)) minutes"
        return status.streak == nil ? "Syncs \(every)." : "Retries sooner after a failure, then \(every)."
    }
}

extension SyncStatus.Failure {
    /// The failure in a sentence, as the settings show it.
    public var message: String {
        switch self {
        case .refused: "Usage Keeper refused the password."
        case let .other(message): message
        }
    }
}

extension SyncStatus {
    /// What the menu shows, once the failures are worth showing.
    public var problem: String? {
        guard warns, let failure = streak?.failure else { return nil }
        return failure == .refused ? failure.message : "Usage Keeper: \(failure.message)"
    }
}
