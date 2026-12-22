import Foundation

/// A replay needs the arrival time of each revision, even if it corrects a
/// much older request. Never infer that arrival from the request timestamp.
struct KeeperSnapshot: Sendable {
    struct Revision: Sendable {
        let event: UsageEvent
        let observedAt: Date
    }

    let asOf: Date
    let events: [UsageEvent]

    /// Latest known revision wins globally, before selecting an account or
    /// checking the corrected request time. Input order breaks arrival ties.
    init(revisions: [Revision], asOf: Date) {
        self.asOf = asOf
        var latest: [String: Revision] = [:]
        for revision in revisions where revision.observedAt <= asOf && revision.event.id.hasPrefix("keeper:") {
            let id = revision.event.id
            if let prior = latest[id], prior.observedAt > revision.observedAt { continue }
            latest[id] = revision
        }
        events = latest.values.map(\.event).filter { $0.timestamp <= asOf }.sorted { $0.id < $1.id }
    }
}
