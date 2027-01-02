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

/// Usage of one model by one account (nil for local logs that do not know the account).
public struct ModelUsage: Hashable, Sendable {
    public var account: AccountID?
    public var model: String
    public var dollars: Double
}

/// hubbar's own copy of the usage history: every request it has seen, and quota readings over
/// time. Raw requests are kept, so importing the same request twice is harmless, and the hourly
/// totals beside them hold tokens, so a change in `ListPrice` reweighs the past.
public struct HistoryStore: Sendable {
    let db: DatabaseQueue
    private let recent = RecentCharges()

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
        // What the events add up to, since adding up weeks of them takes long and is asked often.
        // Events are only ever added, and the trigger counts each in the write that adds it, also
        // one that comes in late.
        migrator.registerMigration("v4") { db in
            try db.execute(sql: """
                CREATE TABLE hourTotal (
                    hour INTEGER NOT NULL, account TEXT NOT NULL, model TEXT NOT NULL,
                    input INTEGER NOT NULL, output INTEGER NOT NULL, cacheRead INTEGER NOT NULL, cacheWrite INTEGER NOT NULL,
                    PRIMARY KEY (hour, account, model)
                ) WITHOUT ROWID;
                CREATE TABLE eventSpan (source TEXT PRIMARY KEY, first DOUBLE NOT NULL, last DOUBLE NOT NULL) WITHOUT ROWID;

                INSERT INTO hourTotal
                SELECT CAST(timestamp / 3600 AS INTEGER) * 3600, IFNULL(account, ''), model, SUM(input), SUM(output), SUM(cacheRead), SUM(cacheWrite)
                FROM event GROUP BY 1, 2, 3;
                INSERT INTO eventSpan SELECT substr(id, 1, instr(id, ':')), MIN(timestamp), MAX(timestamp) FROM event GROUP BY 1;

                CREATE TRIGGER eventAdded AFTER INSERT ON event BEGIN
                    INSERT INTO hourTotal
                    VALUES (CAST(NEW.timestamp / 3600 AS INTEGER) * 3600, IFNULL(NEW.account, ''), NEW.model, NEW.input, NEW.output, NEW.cacheRead, NEW.cacheWrite)
                    ON CONFLICT DO UPDATE SET input = input + excluded.input, output = output + excluded.output,
                        cacheRead = cacheRead + excluded.cacheRead, cacheWrite = cacheWrite + excluded.cacheWrite;
                    INSERT INTO eventSpan VALUES (substr(NEW.id, 1, instr(NEW.id, ':')), NEW.timestamp, NEW.timestamp)
                    ON CONFLICT DO UPDATE SET first = MIN(first, excluded.first), last = MAX(last, excluded.last);
                END;
                """)
        }
        // Nothing for a machine that can't tell, and for every reading from before.
        migrator.registerMigration("v5") { db in
            try db.alter(table: "machineSample") { $0.add(column: "gpuPercent", .double) }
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

    /// The oldest and newest stored event of `source`, which is what ids start with (like `keeper:`).
    public func span(of source: String) throws -> ClosedRange<Date>? {
        try db.read { db in
            let row = try Row.fetchOne(db, sql: "SELECT first, last FROM eventSpan WHERE source = ?", arguments: [source])
            return row.map { Date(timeIntervalSince1970: $0[0]) ... Date(timeIntervalSince1970: $0[1]) }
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

    /// What each request used and nothing else about it. Weeks of them are read often, so those of
    /// the last read stay in memory.
    public func charges(from start: Date, to end: Date) throws -> [Charge] { try recent.read(db, from: start, to: end) }

    /// Every hour's totals between two moments, as the columns hour, account ('' when unknown),
    /// model and the tokens. Whole hours are already added up; only the events in the parts of an
    /// hour at both ends are still to be, so an hour can come up twice.
    private static func totals(from start: Date, to end: Date) -> SQLRequest<Row> {
        let start = start.timeIntervalSince1970, end = end.timeIntervalSince1970
        let firstWhole = (start / 3600).rounded(.up) * 3600, lastWhole = max(firstWhole, (end / 3600).rounded(.down) * 3600)
        return """
            SELECT hour, account, model, input, output, cacheRead, cacheWrite FROM hourTotal WHERE hour >= \(firstWhole) AND hour < \(lastWhole)
            UNION ALL
            SELECT CAST(timestamp / 3600 AS INTEGER) * 3600, IFNULL(account, ''), model, input, output, cacheRead, cacheWrite
            FROM event WHERE timestamp >= \(start) AND timestamp < \(min(firstWhole, end))
            UNION ALL
            SELECT CAST(timestamp / 3600 AS INTEGER) * 3600, IFNULL(account, ''), model, input, output, cacheRead, cacheWrite
            FROM event WHERE timestamp >= \(lastWhole) AND timestamp < \(end)
            """
    }

    /// List price dollars spent per hour and account, for hours that saw any use.
    public func hourly(from start: Date, to end: Date) throws -> [HourUsage] {
        let rows = try db.read { db in
            try SQLRequest<Row>("""
                SELECT hour, account, model, SUM(input) AS input, SUM(output) AS output, SUM(cacheRead) AS cacheRead, SUM(cacheWrite) AS cacheWrite
                FROM (\(Self.totals(from: start, to: end))) GROUP BY hour, account, model
                """).fetchAll(db)
        }
        var totals: [HourKey: Double] = [:]
        for row in rows {
            let model: String = row["model"]
            let key = HourKey(hour: row["hour"], account: row["account"], provider: Provider(model: model))
            totals[key, default: 0] += ListPrice.of(model: model).dollars(Self.tokens(row))
        }
        return totals
            .map { HourUsage(hour: Date(timeIntervalSince1970: Double($0.key.hour)), account: Self.account($0.key.account), provider: $0.key.provider, dollars: $0.value) }
            .sorted { ($0.hour, $0.account?.rawValue ?? "", $0.provider.displayName) < ($1.hour, $1.account?.rawValue ?? "", $1.provider.displayName) }
    }

    /// List price dollars spent between two moments, per account and model.
    public func spending(from start: Date, to end: Date) throws -> [ModelUsage] {
        try db.read { db in
            try SQLRequest<Row>("""
                SELECT account, model, SUM(input) AS input, SUM(output) AS output, SUM(cacheRead) AS cacheRead, SUM(cacheWrite) AS cacheWrite
                FROM (\(Self.totals(from: start, to: end))) GROUP BY account, model
                """).fetchAll(db)
        }.map { row in
            let model: String = row["model"]
            return ModelUsage(account: Self.account(row["account"]), model: model, dollars: ListPrice.of(model: model).dollars(Self.tokens(row)))
        }
    }

    /// List price dollars one account spent between two moments.
    public func dollars(account: AccountID, from start: Date, to end: Date) throws -> Double {
        try spending(from: start, to: end).reduce(0) { $1.account == account ? $0 + $1.dollars : $0 }
    }

    private static func account(_ stored: String) -> AccountID? { stored.isEmpty ? nil : AccountID(rawValue: stored) }

    private static func tokens(_ row: Row) -> TokenCounts {
        TokenCounts(input: row["input"], output: row["output"], cacheRead: row["cacheRead"], cacheWrite: row["cacheWrite"])
    }

    private struct HourKey: Hashable {
        let hour: Int
        let account: String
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

    private static let sampleColumns = "account, windowSeconds, scope, observedAt, usedPercent, resetsAt"

    /// From `sampleColumns`, by place: weeks of readings are read often, and names are slow.
    private static func sample(_ row: Row) -> QuotaSample {
        let scope: String = row[2]
        return QuotaSample(
            account: AccountID(rawValue: row[0]),
            observedAt: Date(timeIntervalSince1970: row[3]),
            window: QuotaWindow(
                length: .seconds(row[1]),
                scope: scope.isEmpty ? .everything : .only(scope),
                usedPercent: row[4],
                resetsAt: (row[5] as Double?).map(Date.init(timeIntervalSince1970:))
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
                    SELECT \(Self.sampleColumns) FROM quotaSample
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
            try Array(Row.fetchCursor(db, sql: "SELECT \(Self.sampleColumns) FROM quotaSample WHERE account = ? ORDER BY observedAt", arguments: [account.rawValue]).map(Self.sample))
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
                INSERT OR REPLACE INTO machineSample (machineID, observedAt, cpuPercent, memoryUsedBytes, memoryTotalBytes, load1m, gpuPercent)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """)
            for sample in samples {
                try statement.execute(arguments: [
                    machineID,
                    sample.observedAt.timeIntervalSince1970,
                    sample.cpuPercent,
                    Int64(bitPattern: sample.memoryUsedBytes),
                    Int64(bitPattern: sample.memoryTotalBytes),
                    sample.load1m,
                    sample.gpuPercent,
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
                    load1m: row["load1m"],
                    gpuPercent: row["gpuPercent"]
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
