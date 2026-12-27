import Foundation
import GRDB

/// A quota reading for one account, kept so `Calibration` can learn what a percent is worth.
public struct QuotaSample: Hashable, Sendable {
    public var account: AccountID
    public var observedAt: Date
    public var window: QuotaWindow

    public init(account: AccountID, observedAt: Date, window: QuotaWindow) {
        self.account = account
        self.observedAt = observedAt
        self.window = window
    }
}

/// Usage spent in one hour, by one account (nil for local logs that do not know the account), on
/// one provider's models.
public struct HourUsage: Hashable, Sendable {
    public var hour: Date
    public var account: AccountID?
    public var provider: Provider
    public var dollars: Double
}

/// hubbar's own copy of the usage history: every request it has seen, and quota readings over
/// time. Raw requests are kept (not hourly totals), so a change in `ListPrice` reweighs the past
/// and importing the same request twice is harmless.
public struct HistoryStore: Sendable {
    let db: DatabaseQueue

    public static func defaultFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appending(path: "Library/Application Support/hubbar/history.sqlite")
    }

    /// Opens the store at `file`, or an in-memory one when nil.
    public init(file: URL?) throws {
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            db = try DatabaseQueue(path: file.path)
        } else {
            db = try DatabaseQueue()
        }
        try Self.migrator.migrate(db)
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "event") { t in
                t.primaryKey("id", .text)
                t.column("timestamp", .double).notNull().indexed()
                t.column("account", .text)
                t.column("model", .text).notNull()
                t.column("input", .integer).notNull()
                t.column("output", .integer).notNull()
                t.column("cacheRead", .integer).notNull()
                t.column("cacheWrite", .integer).notNull()
            }
            try db.create(table: "quotaSample") { t in
                t.column("account", .text).notNull()
                t.column("windowSeconds", .integer).notNull()
                t.column("observedAt", .double).notNull()
                t.column("usedPercent", .double).notNull()
                t.column("resetsAt", .double)
                t.primaryKey(["account", "windowSeconds", "observedAt"])
            }
            // One-off facts about the store, like whether the local logs were imported.
            try db.create(table: "meta") { t in
                t.primaryKey("key", .text)
                t.column("value", .text).notNull()
            }
        }
        migrator.registerMigration("v2") { db in
            try db.create(table: "creditLedger") { t in
                t.primaryKey("id", .text)
                t.column("sourceID", .text).notNull().indexed()
                t.column("timestamp", .double).notNull()
                t.column("amountDollars", .double).notNull()
                t.column("note", .text)
            }
            try db.create(table: "machineSample") { t in
                t.column("machineID", .text).notNull()
                t.column("observedAt", .double).notNull()
                t.column("cpuPercent", .double).notNull()
                t.column("memoryUsedBytes", .integer).notNull()
                t.column("memoryTotalBytes", .integer).notNull()
                t.column("load1m", .double).notNull()
                t.primaryKey(["machineID", "observedAt"])
            }
        }
        // A limit on one model has the length of the limit on everything, so what a limit covers
        // is part of its key. Every reading from before was of a limit on everything ('').
        migrator.registerMigration("v3") { db in
            try db.create(table: "quotaSampleScoped") { t in
                t.column("account", .text).notNull()
                t.column("windowSeconds", .integer).notNull()
                t.column("scope", .text).notNull().defaults(to: "")
                t.column("observedAt", .double).notNull()
                t.column("usedPercent", .double).notNull()
                t.column("resetsAt", .double)
                t.primaryKey(["account", "windowSeconds", "scope", "observedAt"])
            }
            try db.execute(sql: """
                INSERT INTO quotaSampleScoped (account, windowSeconds, observedAt, usedPercent, resetsAt)
                SELECT account, windowSeconds, observedAt, usedPercent, resetsAt FROM quotaSample
                """)
            try db.drop(table: "quotaSample")
            try db.rename(table: "quotaSampleScoped", to: "quotaSample")
        }
        return migrator
    }

    // MARK: Events

    /// Adds the events not stored yet and returns how many were new.
    @discardableResult
    public func insert(_ events: [UsageEvent]) throws -> Int {
        try db.write { db in
            let statement = try db.makeStatement(sql: """
                INSERT OR IGNORE INTO event (id, timestamp, account, model, input, output, cacheRead, cacheWrite)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """)
            var added = 0
            for event in events {
                try statement.execute(arguments: [
                    event.id, event.timestamp.timeIntervalSince1970, event.account?.rawValue, event.model,
                    event.tokens.input, event.tokens.output, event.tokens.cacheRead, event.tokens.cacheWrite,
                ])
                added += db.changesCount
            }
            return added
        }
    }

    /// The newest and oldest stored event whose id starts with `source` (like `keeper:`).
    public func span(of source: String) throws -> ClosedRange<Date>? {
        try db.read { db in
            let row = try Row.fetchOne(db, sql: "SELECT MIN(timestamp), MAX(timestamp) FROM event WHERE id LIKE ? || '%'", arguments: [source])
            guard let low = row?[0] as Double?, let high = row?[1] as Double? else { return nil }
            return Date(timeIntervalSince1970: low) ... Date(timeIntervalSince1970: high)
        }
    }

    public func events(from start: Date, to end: Date) throws -> [UsageEvent] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM event WHERE timestamp >= ? AND timestamp < ? ORDER BY timestamp", arguments: [start.timeIntervalSince1970, end.timeIntervalSince1970]).map { row in
                UsageEvent(
                    id: row["id"],
                    timestamp: Date(timeIntervalSince1970: row["timestamp"]),
                    account: (row["account"] as String?).map(AccountID.init(rawValue:)),
                    model: row["model"],
                    tokens: TokenCounts(input: row["input"], output: row["output"], cacheRead: row["cacheRead"], cacheWrite: row["cacheWrite"])
                )
            }
        }
    }

    /// What each request cost and nothing else about it: weeks of them are read often.
    public func charges(from start: Date, to end: Date) throws -> [Charge] {
        try db.read { db in
            var known: [String: (Provider, ListPrice)] = [:], charges: [Charge] = []
            let rows = try Row.fetchCursor(db, sql: """
                SELECT timestamp, model, input, output, cacheRead, cacheWrite
                FROM event WHERE timestamp >= ? AND timestamp < ? ORDER BY timestamp
                """, arguments: [start.timeIntervalSince1970, end.timeIntervalSince1970])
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

    /// List price dollars spent per hour and account, for hours that saw any use.
    public func hourly(from start: Date, to end: Date) throws -> [HourUsage] {
        let rows = try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT CAST(timestamp / 3600 AS INTEGER) * 3600 AS hour, account, model,
                       SUM(input) AS input, SUM(output) AS output, SUM(cacheRead) AS cacheRead, SUM(cacheWrite) AS cacheWrite
                FROM event WHERE timestamp >= ? AND timestamp < ?
                GROUP BY hour, account, model
                """, arguments: [start.timeIntervalSince1970, end.timeIntervalSince1970])
        }
        var totals: [HourKey: Double] = [:]
        for row in rows {
            let model: String = row["model"]
            let key = HourKey(hour: row["hour"], account: row["account"], provider: Provider(model: model))
            totals[key, default: 0] += ListPrice.of(model: model).dollars(Self.tokens(row))
        }
        return totals
            .map { HourUsage(hour: Date(timeIntervalSince1970: Double($0.key.hour)), account: $0.key.account.map(AccountID.init(rawValue:)), provider: $0.key.provider, dollars: $0.value) }
            .sorted { ($0.hour, $0.account?.rawValue ?? "", $0.provider.displayName) < ($1.hour, $1.account?.rawValue ?? "", $1.provider.displayName) }
    }

    /// List price dollars one account spent between two moments.
    public func dollars(account: AccountID, from start: Date, to end: Date) throws -> Double {
        let rows = try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT model, SUM(input) AS input, SUM(output) AS output, SUM(cacheRead) AS cacheRead, SUM(cacheWrite) AS cacheWrite
                FROM event WHERE account = ? AND timestamp >= ? AND timestamp < ? GROUP BY model
                """, arguments: [account.rawValue, start.timeIntervalSince1970, end.timeIntervalSince1970])
        }
        return rows.reduce(0) { $0 + ListPrice.of(model: $1["model"]).dollars(Self.tokens($1)) }
    }

    private static func tokens(_ row: Row) -> TokenCounts {
        TokenCounts(input: row["input"], output: row["output"], cacheRead: row["cacheRead"], cacheWrite: row["cacheWrite"])
    }

    private struct HourKey: Hashable {
        let hour: Int
        let account: String?
        let provider: Provider
    }

    // MARK: Meta

    public func meta(_ key: String) throws -> String? {
        try db.read { db in try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key]) }
    }

    public func setMeta(_ key: String, _ value: String) throws {
        try db.write { db in try db.execute(sql: "INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", arguments: [key, value]) }
    }

    // MARK: Quota samples

    public func record(_ samples: [QuotaSample]) throws {
        try db.write { db in
            for sample in samples { try Self.insert(sample, in: db) }
        }
    }

    private static func insert(_ sample: QuotaSample, in db: Database) throws {
        try db.execute(sql: """
            INSERT OR REPLACE INTO quotaSample (account, windowSeconds, scope, observedAt, usedPercent, resetsAt)
            VALUES (?, ?, ?, ?, ?, ?)
            """, arguments: [
                sample.account.rawValue, sample.window.length.seconds, sample.window.scope.name ?? "", sample.observedAt.timeIntervalSince1970,
                sample.window.usedPercent, sample.window.resetsAt?.timeIntervalSince1970,
            ])
    }

    private static func sample(_ row: Row) -> QuotaSample {
        let scope: String = row["scope"]
        return QuotaSample(
            account: AccountID(rawValue: row["account"]),
            observedAt: Date(timeIntervalSince1970: row["observedAt"]),
            window: QuotaWindow(
                length: .seconds(row["windowSeconds"]),
                scope: scope.isEmpty ? .everything : .only(scope),
                usedPercent: row["usedPercent"],
                resetsAt: (row["resetsAt"] as Double?).map(Date.init(timeIntervalSince1970:))
            )
        )
    }

    /// Stores only samples whose reading changed or whose heartbeat interval elapsed since the
    /// previous stored reading of that account's limit, keeping SQLite compact while preserving
    /// exact active vs. idle timing for self-bookkeeping.
    @discardableResult
    public func recordIfChanged(_ samples: [QuotaSample], heartbeatInterval: TimeInterval = QuotaBookkeeper.defaultHeartbeat) throws -> Int {
        try db.write { db in
            var written = 0
            for sample in samples {
                let previous = try Row.fetchOne(db, sql: """
                    SELECT * FROM quotaSample
                    WHERE account = ? AND windowSeconds = ? AND scope = ?
                    ORDER BY observedAt DESC LIMIT 1
                    """, arguments: [sample.account.rawValue, sample.window.length.seconds, sample.window.scope.name ?? ""]).map(Self.sample)
                guard QuotaBookkeeper.shouldRecord(sample, after: previous, heartbeatInterval: heartbeatInterval) else { continue }
                try Self.insert(sample, in: db)
                written += 1
            }
            return written
        }
    }

    /// The earliest moment Hubbar recorded a quota sample for `account`, if any.
    public func firstQuotaSampleDate(account: AccountID) throws -> Date? {
        try db.read { db in
            let timestamp = try Double.fetchOne(db, sql: "SELECT MIN(observedAt) FROM quotaSample WHERE account = ?", arguments: [account.rawValue])
            return timestamp.map(Date.init(timeIntervalSince1970:))
        }
    }

    /// The latest reading of each limit that has not reset by `now`. A limit that stopped being
    /// read while others went on is one the provider no longer has.
    public func lastKnownWindows(account: AccountID, now: Date) throws -> [QuotaWindow] {
        let samples = try allSamples(account: account)
        guard let last = samples.last?.observedAt else { return [] }
        let current = Set(samples.filter { last.timeIntervalSince($0.observedAt) <= 2 * QuotaBookkeeper.defaultHeartbeat }.map(\.window.kind))
        let open = samples.filter { current.contains($0.window.kind) && ($0.window.resetsAt ?? .distantPast) > now }
        return WindowSelection.all.resolve(from: Dictionary(grouping: open, by: \.window.kind).values.compactMap { $0.last?.window })
    }

    /// The readings of the account's limits on everything, which is what forecasts learn from. A
    /// limit on one model says nothing about the rest.
    public func quotaSamples(account: AccountID) throws -> [QuotaSample] {
        try allSamples(account: account).filter { $0.window.scope == .everything }
    }

    private func allSamples(account: AccountID) throws -> [QuotaSample] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM quotaSample WHERE account = ? ORDER BY observedAt", arguments: [account.rawValue]).map(Self.sample)
        }
    }

    // MARK: Cloud Credit Ledger

    public func addCreditLedgerEntry(_ entry: CreditLedgerEntry) throws {
        try db.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO creditLedger (id, sourceID, timestamp, amountDollars, note)
                VALUES (?, ?, ?, ?, ?)
                """, arguments: [entry.id, entry.sourceID, entry.timestamp.timeIntervalSince1970, entry.amountDollars, entry.note])
        }
    }

    public func deleteCreditLedgerEntry(id: String) throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM creditLedger WHERE id = ?", arguments: [id])
        }
    }

    public func creditLedger(for sourceID: String) throws -> [CreditLedgerEntry] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM creditLedger WHERE sourceID = ? ORDER BY timestamp DESC", arguments: [sourceID]).map { row in
                CreditLedgerEntry(
                    id: row["id"],
                    sourceID: row["sourceID"],
                    timestamp: Date(timeIntervalSince1970: row["timestamp"]),
                    amountDollars: row["amountDollars"],
                    note: row["note"]
                )
            }
        }
    }

    // MARK: Machine History Cache

    public func recordMachineSamples(_ samples: [MachineSample], machineID: String) throws {
        try db.write { db in
            let statement = try db.makeStatement(sql: """
                INSERT OR REPLACE INTO machineSample (machineID, observedAt, cpuPercent, memoryUsedBytes, memoryTotalBytes, load1m)
                VALUES (?, ?, ?, ?, ?, ?)
                """)
            for sample in samples {
                try statement.execute(arguments: [
                    machineID,
                    sample.observedAt.timeIntervalSince1970,
                    sample.cpuPercent,
                    Int64(bitPattern: sample.memoryUsedBytes),
                    Int64(bitPattern: sample.memoryTotalBytes),
                    sample.load1m,
                ])
            }
        }
    }

    public func machineSamples(machineID: String, since start: Date) throws -> [MachineSample] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM machineSample WHERE machineID = ? AND observedAt >= ? ORDER BY observedAt
                """, arguments: [machineID, start.timeIntervalSince1970]).map { row in
                let used: Int64 = row["memoryUsedBytes"]
                let total: Int64 = row["memoryTotalBytes"]
                return MachineSample(
                    observedAt: Date(timeIntervalSince1970: row["observedAt"]),
                    cpuPercent: row["cpuPercent"],
                    memoryUsedBytes: UInt64(bitPattern: used),
                    memoryTotalBytes: UInt64(bitPattern: total),
                    load1m: row["load1m"]
                )
            }
        }
    }

    public func pruneMachineSamples(olderThan cutoff: Date) throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM machineSample WHERE observedAt < ?", arguments: [cutoff.timeIntervalSince1970])
        }
    }
}
