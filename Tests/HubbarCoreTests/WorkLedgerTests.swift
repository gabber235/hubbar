import Foundation
import GRDB
import Testing
@testable import HubbarCore

struct WorkLedgerTests {
    private let start = Date(timeIntervalSince1970: 1_766_743_200)

    private func run(_ id: String, from: Double, to: Double?, in piece: String = "one", provider: Provider = .claude, reported: Double? = nil, on machine: String? = nil) -> WorkRun {
        WorkRun(id: id, thread: id == "helper" ? "helper" : piece, piece: piece, title: piece, provider: provider, start: start + from, end: to.map { start + $0 }, reported: reported, machine: machine)
    }
    /// Only what came out, so the price of it is simple: $20 a million with Claude, $10 with Codex.
    private func charge(_ at: Double, _ dollars: Double, _ provider: Provider = .claude) -> Charge {
        Charge(at: start + at, model: provider == .claude ? "claude-opus-5-6" : "gpt-6.1-sol", tokens: TokenCounts(output: Int((dollars * (provider == .claude ? 50_000 : 100_000)).rounded())))
    }
    private func request(_ at: Double, _ dollars: Double, in thread: String?, helper: Bool = false) -> AgentRequest { AgentRequest(charge: charge(at, dollars), thread: thread, isHelper: helper) }
    private func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-6 } ?? false }

    @Test func `a charge goes to what ran then, by how fast each used tokens`() {
        let ledger = WorkLedger(
            runs: [run("a", from: 0, to: 100, in: "slow", reported: 1), run("b", from: 0, to: 100, in: "fast", reported: 3), run("c", from: 0, to: 100, in: "other", provider: .codex, reported: 9)],
            charges: [charge(50, 8), charge(60, 5, .codex)], now: start + 1000
        )
        let cost = Dictionary(uniqueKeysWithValues: ledger.pieces.map { ($0.title, $0.dollars.values.reduce(0, +)) })
        #expect(near(cost["slow"], 2) && near(cost["fast"], 6) && near(cost["other"], 5))
        #expect(ledger.together.mapValues(\.divided) == [.claude: 1, .codex: 0])
    }

    @Test func `a charge while nothing ran here came from elsewhere`() {
        let ledger = WorkLedger(runs: [run("a", from: 0, to: 100)], charges: [charge(50, 3), charge(115, 1), charge(500, 1), charge(50, 2, .codex)], now: start + 1000)
        // One just after its end is still its own.
        #expect(near(ledger.together[.claude]?.elsewhere, 0.2) && near(ledger.together[.codex]?.elsewhere, 1))
        #expect(near(ledger.pieces.first?.dollars[.claude], 4))
    }

    @Test func `a helper's work is part of the piece it was started for`() throws {
        let ledger = WorkLedger(runs: [run("a", from: 0, to: 100), run("helper", from: 10, to: 60)], charges: [charge(50, 3)], now: start + 1000)
        let piece = try #require(ledger.pieces.first)
        #expect(ledger.pieces.count == 1)
        #expect((piece.runs, piece.helpers, piece.worked) == (2, 1, 150))
        #expect(!piece.isRunning)
    }

    @Test func `a request its own agent tells of goes to its thread and is counted once`() throws {
        let runs = [run("a", from: 0, to: 100, in: "one", on: "forge"), run("b", from: 0, to: 100, in: "two", on: "forge"), run("c", from: 0, to: 100, in: "three", on: "vault")]
        // The hub has both of forge's, a moment later, and one that vault can't tell of.
        let ledger = WorkLedger(
            runs: runs, charges: [charge(51, 9), charge(61, 1), charge(70, 4)],
            requests: ["forge": [request(50, 9, in: "one"), request(60, 1, in: "two"), request(65, 2, in: nil)]], now: start + 1000
        )
        let cost = Dictionary(uniqueKeysWithValues: ledger.pieces.map { ($0.title, $0.dollars[.claude] ?? 0) })
        #expect(near(cost["one"], 9) && near(cost["two"], 1) && near(cost["three"], 4))
        let claude = try #require(ledger.together[.claude])
        #expect(near(claude.week.output, 16) && near(claude.elsewhere, 2.0 / 16) && claude.divided == 0)
    }

    @Test func `two requests alike need two charges`() {
        let ledger = WorkLedger(runs: [run("a", from: 0, to: 100, on: "forge")], charges: [charge(50, 3), charge(52, 3), charge(5000, 3)], requests: ["forge": [request(50, 3, in: "one"), request(51, 3, in: "one")]], now: start + 9000)
        // The third is the same size, but hours later.
        #expect(near(ledger.pieces.first?.dollars[.claude], 6) && near(ledger.together[.claude]?.elsewhere, 1.0 / 3))
    }

    @Test func `what it took lately is told in steps, its helpers apart, and when it was worked on`() throws {
        let now = 20_000.0, first = now - WorkLedger.step * Double(WorkLedger.steps)
        let ledger = WorkLedger(
            runs: [run("old", from: 0, to: 50, on: "forge"), run("a", from: first - 100, to: first + 200, on: "forge"), run("helper", from: first + 150, to: first + 400, on: "forge"), run("b", from: first + 1000, to: nil, on: "forge")],
            charges: [],
            requests: ["forge": [request(10, 8, in: "one"), request(first + 10, 1, in: "one"), request(first + 20, 2, in: "one", helper: true), request(first + 190, 4, in: "helper"), request(now - 5, 5, in: "one")]], now: start + now
        )
        let piece = try #require(ledger.pieces.first), steps = try #require(piece.steps[.claude])
        #expect(steps.map { $0.start.timeIntervalSince(start) } == [first, first + 180, now - 180])
        #expect(steps.map { $0.own.rounded() } == [1, 0, 5])
        #expect(steps.map { $0.helpers.rounded() } == [2, 4, 0])
        let times = piece.times.flatMap { [$0.lowerBound, $0.upperBound] }.map { $0.timeIntervalSince(start) }
        #expect(times == [first, first + 400, first + 1000, now])
        #expect(near(piece.dollars[.claude], 20) && piece.isRunning)
        #expect(near(ledger.running.first?.spent, 5))
    }

    @Test func `the pace is that of the last quarter of an hour, and the coming hour looks back further`() throws {
        let now = 8.0 * 86_400
        let ledger = WorkLedger(
            runs: [run("a", from: 0, to: nil, on: "forge")], charges: [],
            requests: ["forge": [request(10, 100, in: "one"), request(now - 7200, 6, in: "one"), request(now - 1800, 8, in: "one"), request(now - 60, 2, in: "one")]], now: start + now
        )
        let claude = try #require(ledger.together[.claude])
        #expect(near(claude.pace, 8))
        #expect(near(claude.nextHour, 0.3 * 8 + 0.5 * 10 + 0.2 * 16 / 3))
        // The first was more than a week before.
        #expect(near(claude.week.total, 16) && near(ledger.pieces.first?.week[.claude], 16) && near(ledger.pieces.first?.dollars[.claude], 116))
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
        // 10 out at $25 a million, 900 read at $0.50 and 100 written for an hour at $10.
        #expect(try abs(#require(runs[0].reported) - 0.0017) < 1e-12)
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
