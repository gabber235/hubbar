import Foundation
import GRDB
import Synchronization

/// The charges of the last weeks, kept in memory between reads, so each read only takes from the
/// history what was added since the one before, also when that was charged earlier.
final class RecentCharges: Sendable {
    private struct Kept {
        /// In the order of time, and all there are from `start` on up to the row `newest`.
        var charges: [Charge] = []
        var start = Date.distantFuture
        var newest: Int64 = 0
    }

    private let kept = Mutex(Kept())

    /// Every charge between two moments. `start` is meant to move along with the time: one before
    /// the last reads everything again.
    func read(_ db: DatabaseQueue, from start: Date, to end: Date) throws -> [Charge] {
        try kept.withLock { kept in
            if start < kept.start { kept = Kept() }
            let (added, newest) = try db.read { db in try (Self.charges(db, after: kept.newest, from: start), Int64.fetchOne(db, sql: "SELECT MAX(rowid) FROM event") ?? 0) }
            if !added.isEmpty {
                kept.charges += added
                kept.charges.sort { $0.at < $1.at }
            }
            kept.charges.removeFirst(kept.charges.firstIndex { $0.at >= start } ?? kept.charges.count)
            (kept.start, kept.newest) = (start, newest)
            return Array(kept.charges[..<((kept.charges.lastIndex { $0.at < end } ?? -1) + 1)])
        }
    }

    /// Events are only ever added, so a row that came later has a higher number. Without an index
    /// SQLite goes by that number; by time it would pass all these weeks again.
    private static func charges(_ db: Database, after row: Int64, from start: Date) throws -> [Charge] {
        var known: [String: (Provider, ListPrice)] = [:], charges: [Charge] = []
        let rows = try Row.fetchCursor(db, sql: """
            SELECT timestamp, model, input, output, cacheRead, cacheWrite
            FROM event NOT INDEXED WHERE rowid > ? AND timestamp >= ?
            """, arguments: [row, start.timeIntervalSince1970])
        while let row = try rows.next() {
            let model: String = row[1]
            let (provider, price) = known[model] ?? (Provider(model: model), ListPrice.of(model: model))
            known[model] = (provider, price)
            charges.append(Charge(
                at: Date(timeIntervalSince1970: row[0]), provider: provider,
                dollars: price.dollars(TokenCounts(input: row[2], output: row[3], cacheRead: row[4], cacheWrite: row[5]))
            ))
        }
        return charges
    }
}
