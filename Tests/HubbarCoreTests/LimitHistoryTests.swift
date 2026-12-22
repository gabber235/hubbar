import Foundation
import GRDB
import Testing
@testable import HubbarCore

/// Readings of limits on one model are kept apart from those on everything.
struct LimitHistoryTests {
    let a = AccountID(rawValue: "a")
    let morning = date("2026-11-28T08:00:00Z")
    let week = date("2026-12-01T00:00:00Z")

    func sample(_ used: Double, _ scope: LimitScope = .everything, length: WindowLength = .weekly, at time: Date? = nil) -> QuotaSample {
        QuotaSample(account: a, observedAt: time ?? morning, window: QuotaWindow(length: length, scope: scope, usedPercent: used, resetsAt: week))
    }

    @Test func aModelsLimitNeverReplacesOrTeachesTheGeneralOne() throws {
        let store = try HistoryStore(file: nil)
        #expect(try store.recordIfChanged([sample(41), sample(63, .only("Opus"))]) == 2)
        #expect(try store.recordIfChanged([sample(41), sample(63, .only("Opus"))]) == 0)
        #expect(try store.quotaSamples(account: a) == [sample(41)])
        #expect(try store.lastKnownWindows(account: a, now: morning).map(\.kind.label) == ["Weekly", "Weekly Opus"])
    }

    @Test func aLimitTheProviderDroppedIsNotKnownAnyMore() throws {
        let store = try HistoryStore(file: nil)
        try store.record([sample(10, length: .seconds(2_592_000), at: morning - 86_400), sample(41)])
        #expect(try store.lastKnownWindows(account: a, now: morning).map(\.length) == [.weekly])
    }

    @Test func aStoreFromBeforeKeepsEveryReading() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "hubbar-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "history.sqlite")
        do {
            let old = try DatabaseQueue(path: file.path)
            try HistoryStore.migrator.migrate(old, upTo: "v2")
            try old.write { db in
                for (seconds, used, resets) in [(604_800, 41.0, week.timeIntervalSince1970 as Double?), (18_000, 100, nil)] {
                    try db.execute(sql: "INSERT INTO quotaSample (account, windowSeconds, observedAt, usedPercent, resetsAt) VALUES ('a', ?, ?, ?, ?)", arguments: [seconds, morning.timeIntervalSince1970, used, resets])
                }
            }
        }
        let kept = try HistoryStore(file: file).quotaSamples(account: a)
        #expect(Set(kept) == [sample(41), QuotaSample(account: a, observedAt: morning, window: QuotaWindow(length: .fiveHours, usedPercent: 100, resetsAt: nil))])
    }
}
