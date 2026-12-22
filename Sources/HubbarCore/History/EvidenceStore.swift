import CryptoKit
import Foundation
import GRDB

/// Immutable facts available at a decision. Nil means unobserved, distinct
/// from no active turns, no credit, or a confirmed empty account.
struct DecisionEvidence: Codable, Sendable {
    enum Origin: String, Codable { case voluntary, helper }
    struct Reading: Codable, Sendable {
        let account: AccountID
        let seconds: Int
        let observedAt: Date
        let usedPercent: Double
        let reset: Date?
    }

    let id: UUID
    let time: Date
    /// Explicit attestation that both local and Keeper collection were
    /// continuous from this time through capture. Never infer it from rows.
    var coveredSince: Date?
    var origin: Origin?
    var active: [TurnID]?
    var route: [AccountID]?
    var credits: Double?
    var creditSource: String?
    var creditObservedAt: Date?
    var keeperObservedAt: Date?
    var readings: [Reading] = []
}

/// Separate local evaluation store. No default path or connection to HistoryStore.
/// All dates passed to writes are observation times, never inferred from events.
struct EvidenceStore: Sendable {
    enum Failure: Error { case futureReading, expired, outOfOrder }
    private let queue: DatabaseQueue
    static let retention: TimeInterval = 28 * 86400

    init(file: URL) throws {
        queue = try DatabaseQueue(path: file.path)
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS journal (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT, arrived REAL NOT NULL, payload BLOB NOT NULL
                );
                CREATE INDEX IF NOT EXISTS arrivals ON journal(arrived);
                CREATE TABLE IF NOT EXISTS cursor (
                    stream TEXT PRIMARY KEY, updated REAL NOT NULL, state BLOB NOT NULL
                );
                CREATE TABLE IF NOT EXISTS decision (
                    id TEXT PRIMARY KEY, captured REAL NOT NULL, through INTEGER NOT NULL, facts BLOB NOT NULL
                );
                CREATE TABLE IF NOT EXISTS retention (cutoff REAL NOT NULL);
                """)
        }
    }

    private enum Entry: Codable {
        case keeper([UsageEvent])
        case local(stream: UUID, restarted: Bool, requests: [LocalRequest], turns: [TurnActivity])
    }

    private struct Cursor: Codable {
        let identity: UUID
        let boundary: Data
        let parser: LocalActivity
    }

    /// Only a digest of the bytes preceding the offset survives. The caller
    /// supplies a stable file identity to detect replacement by a longer file.
    private static func boundary(_ bytes: Data, at offset: Int) -> Data {
        Data(SHA256.hash(data: bytes.prefix(offset).suffix(512)))
    }

    private func append(_ entry: Entry, at time: Date, in db: Database) throws {
        try db.execute(sql: "INSERT INTO journal(arrived, payload) VALUES (?, ?)",
                       arguments: [time.timeIntervalSince1970, try JSONEncoder().encode(entry)])
    }

    func recordKeeper(_ events: [UsageEvent], arrived: Date) throws {
        try queue.write { db in
            try prune(at: arrived, in: db)
            try append(.keeper(events.filter { $0.id.hasPrefix("keeper:") }), at: arrived, in: db)
        }
    }

    /// Accept a file image (which can be mapped). Decode only new complete
    /// lines. The cursor and metadata commit together or both roll back.
    @discardableResult
    func ingest(_ bytes: Data, stream: UUID, identity: UUID, client: LocalActivity.Client, arrived: Date,
                keepingSince: Date = .distantPast) throws -> Int {
        try queue.write { db in
            try prune(at: arrived, in: db)
            let row = try Row.fetchOne(db, sql: "SELECT updated, state FROM cursor WHERE stream = ?",
                                       arguments: [stream.uuidString])
            if let row, (row["updated"] as Double) > arrived.timeIntervalSince1970 {
                throw Failure.outOfOrder
            }
            let data: Data? = row?["state"]
            let old = try data.map { try JSONDecoder().decode(Cursor.self, from: $0) }
            var parser = LocalActivity(client)
            var restarted = true
            if let old, old.identity == identity, old.parser.client == client, old.parser.offset <= bytes.count,
               old.boundary == Self.boundary(bytes, at: old.parser.offset) {
                parser = old.parser
                restarted = false
            }
            let start = parser.offset
            parser.consume(bytes.dropFirst(start))
            guard restarted || start != parser.offset else {
                try db.execute(sql: "UPDATE cursor SET updated = ? WHERE stream = ?",
                               arguments: [arrived.timeIntervalSince1970, stream.uuidString])
                return start
            }
            try append(.local(stream: stream, restarted: restarted, requests: parser.requests.values.filter { $0.event.timestamp >= keepingSince },
                              turns: parser.turns.values.filter { $0.start >= keepingSince || $0.end == nil || ($0.end ?? .distantPast) >= keepingSince }), at: arrived, in: db)
            parser.retainCursor()
            let cursor = Cursor(identity: identity, boundary: Self.boundary(bytes, at: parser.offset), parser: parser)
            try db.execute(sql: "INSERT OR REPLACE INTO cursor(stream, updated, state) VALUES (?, ?, ?)",
                           arguments: [stream.uuidString, arrived.timeIntervalSince1970, try JSONEncoder().encode(cursor)])
            return parser.offset
        }
    }

    /// Only persisted observations can bridge consecutive successful scans.
    /// No records from a later decision are used to reconstruct earlier ones.
    func decisions() throws -> [DecisionEvidence] {
        try queue.read { db in
            let decoder = JSONDecoder()
            return try Data.fetchAll(db, sql: "SELECT facts FROM decision ORDER BY captured, rowid")
                .map { try decoder.decode(DecisionEvidence.self, from: $0) }
        }
    }

    func activeTurns() throws -> [TurnID] {
        try queue.read { db in
            let decoder = JSONDecoder()
            let cursors = try Data.fetchAll(db, sql: "SELECT state FROM cursor")
            return try cursors.flatMap { try decoder.decode(Cursor.self, from: $0).parser.turns.keys }
        }
    }

    func capture(_ facts: DecisionEvidence) throws {
        guard facts.keeperObservedAt.map({ $0 <= facts.time }) ?? true,
              facts.creditObservedAt.map({ $0 <= facts.time }) ?? true,
              facts.readings.allSatisfy({ $0.observedAt <= facts.time }) else { throw Failure.futureReading }
        try queue.write { db in
            try prune(at: facts.time, in: db)
            // Freeze insertion order too. A later sync can share this timestamp.
            try db.execute(sql: """
                INSERT INTO decision(id, captured, through, facts)
                VALUES (?, ?, (SELECT COALESCE(MAX(seq), 0) FROM journal), ?)
                """, arguments: [facts.id.uuidString, facts.time.timeIntervalSince1970, try JSONEncoder().encode(facts)])
        }
    }

    struct Snapshot {
        let facts: DecisionEvidence
        let keeper: KeeperSnapshot
        let requests: [LocalRequest]
        let turns: [TurnActivity]
        /// Observations before this boundary have expired, not zero spend.
        let retainedSince: Date
    }

    func snapshot(_ id: UUID) throws -> Snapshot? {
        try queue.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM decision WHERE id = ?", arguments: [id.uuidString])
            else { return nil }
            let facts = try JSONDecoder().decode(DecisionEvidence.self, from: row["facts"])
            let entries = try Row.fetchCursor(db, sql: """
                SELECT arrived, payload FROM journal WHERE seq <= ? AND arrived <= ? ORDER BY seq
                """, arguments: [row["through"] as Int64, row["captured"] as Double])
            var revisions: [KeeperSnapshot.Revision] = []
            var requests: [UUID: [String: LocalRequest]] = [:]
            var turns: [UUID: [TurnID: TurnActivity]] = [:]
            while let entry = try entries.next() {
                let arrived = Date(timeIntervalSince1970: entry["arrived"])
                switch try JSONDecoder().decode(Entry.self, from: entry["payload"]) {
                case let .keeper(events):
                    revisions += events.map { .init(event: $0, observedAt: arrived) }
                case let .local(stream, restarted, batch, activity):
                    if restarted {
                        requests[stream] = [:]
                        turns[stream] = [:]
                    }
                    for request in batch { requests[stream, default: [:]][request.event.id] = request }
                    for turn in activity { turns[stream, default: [:]][turn.id] = turn }
                }
            }
            let cutoff = try Double.fetchOne(db, sql: "SELECT cutoff FROM retention") ?? facts.time.timeIntervalSince1970
            return Snapshot(facts: facts, keeper: KeeperSnapshot(revisions: revisions, asOf: facts.time),
                            requests: requests.values.flatMap { $0.values }, turns: turns.values.flatMap { $0.values },
                            retainedSince: Date(timeIntervalSince1970: cutoff))
        }
    }

    private func prune(at time: Date, in db: Database) throws {
        let now = time.timeIntervalSince1970
        let previous = try Double.fetchOne(db, sql: "SELECT cutoff FROM retention")
        let cutoff = now - Self.retention
        if let previous {
            guard now >= previous else { throw Failure.expired }
            if cutoff <= previous { return }
        }
        try db.execute(sql: "DELETE FROM retention")
        try db.execute(sql: "INSERT INTO retention VALUES (?)", arguments: [cutoff])
        try db.execute(sql: "DELETE FROM journal WHERE arrived < ?", arguments: [cutoff])
        try db.execute(sql: "DELETE FROM decision WHERE captured < ?", arguments: [cutoff])
        try db.execute(sql: "DELETE FROM cursor WHERE updated < ?", arguments: [cutoff])
    }
}
