import Foundation
import GRDB
import Testing
@testable import HubbarCore

struct WorkLedgerTests {
    private let start = Date(timeIntervalSince1970: 1_766_743_200)

    private func run(_ id: String, from: Double, to: Double?, in piece: String = "one", provider: Provider = .claude, reported: Double? = nil, complete: Bool = true) -> WorkRun {
        WorkRun(id: id, thread: id == "helper" ? "helper" : piece, piece: piece, title: piece, provider: provider, start: start + from, end: to.map { start + $0 }, isComplete: complete, reported: reported)
    }
    private func charge(_ at: Double, _ dollars: Double, _ provider: Provider = .claude) -> Charge { Charge(at: start + at, provider: provider, dollars: dollars) }

    @Test func `a charge goes to what ran then, by how fast each used tokens`() {
        let ledger = WorkLedger(
            runs: [run("a", from: 0, to: 100, in: "slow", reported: 1), run("b", from: 0, to: 100, in: "fast", reported: 3), run("c", from: 0, to: 100, in: "other", provider: .codex, reported: 9)],
            charges: [charge(50, 8), charge(60, 5, .codex)], now: start + 1000
        )
        let cost = Dictionary(uniqueKeysWithValues: ledger.pieces.map { ($0.title, $0.dollars.values.reduce(0, +)) })
        #expect(abs(cost["slow"]! - 2) < 1e-6 && abs(cost["fast"]! - 6) < 1e-6 && cost["other"] == 5)
    }

    @Test func `a charge while nothing ran here came from elsewhere`() {
        let ledger = WorkLedger(runs: [run("a", from: 0, to: 100)], charges: [charge(50, 3), charge(115, 1), charge(500, 1), charge(50, 2, .codex)], now: start + 1000)
        // One just after its end is still its own.
        #expect(ledger.elsewhere == [.claude: 0.2, .codex: 1])
        #expect(ledger.pieces.first?.dollars == [.claude: 4])
    }

    @Test func `a helper's work is part of the piece it was started for`() throws {
        let ledger = WorkLedger(runs: [run("a", from: 0, to: 100), run("helper", from: 10, to: 60)], charges: [charge(50, 3)], now: start + 1000)
        let piece = try #require(ledger.pieces.first)
        #expect(ledger.pieces.count == 1)
        #expect((piece.runs, piece.helpers, piece.worked) == (2, 1, 150))
        #expect(!piece.isRunning)
    }

    /// `count` runs of 100 seconds, each charged $1 after 10 seconds and its number in cents after 90.
    private func past(_ count: Int) -> (runs: [WorkRun], charges: [Charge]) {
        let begins = (0 ..< count).map { Double($0) * 200 }
        return (begins.enumerated().map { run("p\($0.offset)", from: $0.element, to: $0.element + 100, in: "p\($0.offset)") }, begins.enumerated().flatMap { [charge($0.element + 10, 1), charge($0.element + 90, Double($0.offset + 1) / 100)] })
    }

    @Test func `what runs will still use follows from runs that lasted as long`() throws {
        let (runs, charges) = past(100), now = 100.0 * 200 + 50
        let ledger = WorkLedger(runs: runs + [run("now", from: now - 50, to: nil, in: "now")], charges: charges + [charge(now - 40, 7)], now: start + now)
        let running = try #require(ledger.running.first), remaining = try #require(running.remaining)
        #expect(running.spent == 7)
        // Only the charge that came after 50 seconds counts: from 1 to 100 cents.
        #expect(abs(remaining.expected - 0.5) < 0.011 && abs(remaining.careful - 0.8) < 0.011)
        #expect(ledger.pieces.first?.isRunning == true)
        let again = WorkLedger(runs: runs + [run("now", from: now - 50, to: nil, in: "now")], charges: charges + [charge(now - 40, 7)], now: start + now)
        #expect(again.together == ledger.together)
    }

    @Test func `nothing is said without enough runs that lasted as long`() throws {
        let (runs, charges) = past(100), now = 100.0 * 200 + 500
        let long = WorkLedger(runs: runs + [run("now", from: now - 400, to: nil)], charges: charges, now: start + now)
        #expect(try #require(long.running.first).remaining == nil)
        #expect(long.together.isEmpty)
        let few = past(29), soon = 29.0 * 200 + 50
        #expect(try #require(WorkLedger(runs: few.runs + [run("now", from: soon - 50, to: nil)], charges: few.charges, now: start + soon).running.first).remaining == nil)
    }
}

struct T3ThreadsTests {
    /// A database with only the parts of T3 Code's that are read.
    private func database(_ fill: (Database) throws -> Void) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "t3-\(UUID()).sqlite")
        try DatabaseQueue(path: file.path).write { db in
            try db.execute(sql: """
                CREATE TABLE orchestration_v2_projection_provider_turns (provider_turn_id TEXT, thread_id TEXT, status TEXT, started_at TEXT, completed_at TEXT, payload_json TEXT);
                CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, payload_json TEXT);
                CREATE TABLE projection_projects (project_id TEXT, title TEXT);
                """)
            try fill(db)
        }
        return file
    }

    @Test func `runs come with the thread they were started for, and what they reported`() throws {
        let file = try database { db in
            try db.execute(sql: """
                INSERT INTO projection_projects VALUES ('p', 'Atlas');
                INSERT INTO orchestration_v2_projection_threads VALUES ('root', 'p', 'Offline mode', '{}'), ('child', NULL, 'Look into caches', '{"lineage":{"rootThreadId":"root"}}');
                INSERT INTO orchestration_v2_projection_provider_turns VALUES
                  ('1', 'root', 'completed', '2026-11-28T08:00:00.000Z', '2026-11-28T08:10:00.000Z', '{"model":"claude-opus-5","nativeTurnRef":{"driver":"claudeAgent"},"turnTokenUsage":{"inputTokens":1000,"cachedInputTokens":900,"cacheCreationTokens":100,"outputTokens":10}}'),
                  ('2', 'child', 'running', '2026-11-28T08:05:00.000Z', NULL, '{"nativeTurnRef":{"driver":"codex"}}'),
                  ('3', 'root', 'failed', '2026-11-28T08:06:00.000Z', NULL, '{"nativeTurnRef":{"driver":"codex"}}'),
                  ('4', 'root', 'completed', '2026-11-28T08:07:00.000Z', '2026-11-28T08:08:00.000Z', '{"nativeTurnRef":{"driver":"other"}}'),
                  ('5', 'root', 'completed', '2026-11-20T08:00:00.000Z', '2026-11-20T08:01:00.000Z', '{"nativeTurnRef":{"driver":"codex"}}');
                """)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let runs = try T3Threads(file: file).runs(since: #require(ISO8601DateFormatter().date(from: "2026-11-27T00:00:00Z")))
        #expect(runs.map(\.id) == ["1", "2"])
        #expect(runs.map(\.piece) == ["root", "root"])
        #expect(runs.map(\.title) == ["Offline mode", "Offline mode"])
        #expect(runs.map(\.project) == ["Atlas", "Atlas"])
        #expect(runs.map(\.provider) == [.claude, .codex])
        #expect(runs[0].end?.timeIntervalSince(runs[0].start) == 600)
        #expect(runs[0].reported == ListPrice.of(model: "claude-opus-5").dollars(TokenCounts(input: 0, output: 10, cacheRead: 900, cacheWrite: 100)))
        #expect(runs[1].end == nil)
    }

    /// The same as `hubbar-node` is tested with.
    @Test func `a thread waits for a command, a pull request or a helper`() throws {
        let file = try database { db in
            try db.execute(sql: """
                INSERT INTO orchestration_v2_projection_threads VALUES ('root', NULL, 'Offline mode', '{}'), ('child', NULL, 'Look into caches', '{"lineage":{"rootThreadId":"root"}}');
                ALTER TABLE orchestration_v2_projection_threads ADD COLUMN active_provider_thread_id TEXT;
                ALTER TABLE orchestration_v2_projection_threads ADD COLUMN archived_at TEXT;
                ALTER TABLE orchestration_v2_projection_threads ADD COLUMN deleted_at TEXT;
                CREATE TABLE orchestration_v2_projection_provider_threads (provider_thread_id TEXT, thread_id TEXT, driver TEXT, updated_at TEXT, payload_json TEXT);
                CREATE TABLE orchestration_v2_projection_subagents (thread_id TEXT, status TEXT, started_at TEXT, updated_at TEXT);
                UPDATE orchestration_v2_projection_threads SET active_provider_thread_id = 's-' || thread_id;
                UPDATE orchestration_v2_projection_threads SET payload_json = '{"pullRequests":[
                  {"repository":"studio/atlas","number":41,"watch":{"startedAt":"2026-11-28T08:00:00.000Z","checksPending":true}},
                  {"repository":"studio/atlas","number":42,"watch":{"startedAt":"2026-11-28T08:00:00.000Z","checksPending":false,"until":"merged"}},
                  {"repository":"studio/atlas","number":43,"watch":{"startedAt":"2026-11-28T08:00:00.000Z","checksPending":false}},
                  {"repository":"studio/atlas","number":44}]}' WHERE thread_id = 'root';
                INSERT INTO orchestration_v2_projection_threads VALUES ('old', 'p', 'Old', '{}', 's-old', '2026-11-01T08:00:00.000Z', NULL);
                INSERT INTO orchestration_v2_projection_provider_threads VALUES
                  ('s-root', 'root', 'claudeAgent', '2026-11-28T08:00:00.000Z', '{"pendingBackgroundTasks":[{"taskId":"server","awaited":null}]}'),
                  ('s-child', 'child', 'claudeAgent', '2026-11-28T08:00:00.000Z', '{"pendingBackgroundTasks":[{"taskId":"tests","awaited":true}]}'),
                  ('s-old', 'old', 'claudeAgent', '2026-11-28T08:00:00.000Z', '{"pendingBackgroundTasks":[{"taskId":"tests","awaited":true}]}');
                INSERT INTO orchestration_v2_projection_subagents VALUES ('root', 'running', '2026-11-28T08:00:00.000Z', '2026-11-28T08:00:00.000Z'), ('root', 'completed', NULL, '2026-11-28T08:00:00.000Z');
                """)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let waits = try T3Threads(file: file).waiting()
        #expect(Set(waits.map { "\($0.thread) \($0.cause) \($0.about ?? "")" }) == ["root checks studio/atlas#41", "root merge studio/atlas#42", "root helper ", "child task "])
        #expect(waits.allSatisfy { $0.piece == "root" && $0.title == "Offline mode" && $0.provider == .claude })
    }

    @Test func `a value of another kind than expected is a failure, not a crash`() throws {
        let file = try database { try $0.execute(sql: """
            INSERT INTO orchestration_v2_projection_threads VALUES ('root', NULL, NULL, '{}');
            INSERT INTO orchestration_v2_projection_provider_turns VALUES ('1', 'root', 'running', '2026-11-28T08:00:00.000Z', NULL, '{"nativeTurnRef":{"driver":"codex"}}');
            """) }
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(throws: T3Threads.Failure.unreadable) { try T3Threads(file: file).runs(since: .distantPast) }
    }

    @Test func `a Mac without T3 Code and a database it doesn't know are told apart`() throws {
        #expect(throws: T3Threads.Failure.notHere) { try T3Threads(file: URL(filePath: "/nowhere/t3.sqlite")).runs(since: .distantPast) }
        let other = FileManager.default.temporaryDirectory.appending(path: "other-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: other) }
        try DatabaseQueue(path: other.path).write { try $0.execute(sql: "CREATE TABLE something (id TEXT)") }
        #expect(throws: T3Threads.Failure.unreadable) { try T3Threads(file: other).runs(since: .distantPast) }
    }
}
