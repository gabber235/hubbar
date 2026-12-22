import Foundation

/// Replays the history into forecasts, away from the main actor and one at a time. The last
/// forecast stands until a new one is ready.
@MainActor
final class ForecastRunner {
    /// The forecast moves slowly, so while nothing it is about changes, this often is plenty.
    private static let interval: TimeInterval = 300

    /// What a forecast is about. Quotas and spend change on every read and can wait; these cannot.
    private struct Subject: Equatable {
        var pools: Set<Pool>
        var settings: [String: Config.AccountSettings]
        var credits: Set<String>

        init(_ outlook: Outlook) {
            pools = Set(outlook.pools)
            settings = outlook.settings
            credits = Set(outlook.credits.keys)
        }
    }

    private var last: (subject: Subject, at: Date)?
    private var running = false

    /// Makes a new forecast when the last one is old or about something else. `inputs` is asked
    /// again at the end: when its subject changed meanwhile, the result is dropped and made anew.
    func refresh(
        store: HistoryStore,
        now: Date,
        inputs: @escaping @MainActor () -> Outlook,
        done: @escaping @MainActor ([String: PoolOutlook], [String: PoolStats]) -> Void
    ) {
        guard !running else { return }
        let outlook = inputs()
        let subject = Subject(outlook)
        if let last, last.subject == subject, now.timeIntervalSince(last.at) < Self.interval { return }
        running = true
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { (try outlook.compute(store: store, now: now), try outlook.stats(store: store, now: now)) }
            }.value
            running = false
            // A failed replay keeps the last forecast; the next read of a source tries again.
            guard case let .success((outlooks, stats)) = result else { return }
            guard Subject(inputs()) == subject else { return refresh(store: store, now: now, inputs: inputs, done: done) }
            last = (subject, now)
            done(outlooks, stats)
        }
    }
}
