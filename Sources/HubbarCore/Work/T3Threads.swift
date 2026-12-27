import Foundation
import GRDB

/// The threads T3 Code worked on, on this Mac: their titles, when each run began and ended, and how
/// many tokens it reported. It reads no message, and never writes.
///
/// This is T3 Code's own database and not something it promises to keep. When it changes, this
/// fails with words, and only what is built on it goes missing.
public struct T3Threads: Sendable {
    public enum Failure: Error, Equatable { case notHere, unreadable }

    let file: URL

    public init(file: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".t3/userdata/statev2.sqlite")) { self.file = file }

    /// Every run that began after `start`, whoever began it.
    public func runs(since start: Date) throws(Failure) -> [WorkRun] {
        guard FileManager.default.fileExists(atPath: file.path) else { throw .notHere }
        var configuration = Configuration()
        configuration.readonly = true
        configuration.busyMode = .timeout(2)
        do {
            return try DatabaseQueue(path: file.path, configuration: configuration).read { db in
                try Row.fetchAll(db, sql: Self.query, arguments: [start.formatted(.iso8601)]).compactMap(Self.run)
            }
        } catch { throw .unreadable }
    }

    private static let query = """
        SELECT turn.provider_turn_id AS id, turn.thread_id AS thread, turn.status AS status, turn.started_at AS start, turn.completed_at AS "end",
               json_extract(turn.payload_json, '$.nativeTurnRef.driver') AS driver, json_extract(turn.payload_json, '$.model') AS model,
               json_extract(turn.payload_json, '$.turnTokenUsage.inputTokens') AS input, json_extract(turn.payload_json, '$.turnTokenUsage.outputTokens') AS output,
               json_extract(turn.payload_json, '$.turnTokenUsage.cachedInputTokens') AS cacheRead, json_extract(turn.payload_json, '$.turnTokenUsage.cacheCreationTokens') AS cacheWrite,
               COALESCE(root.thread_id, thread.thread_id) AS piece, COALESCE(root.title, thread.title) AS title, project.title AS project
        FROM orchestration_v2_projection_provider_turns AS turn
        JOIN orchestration_v2_projection_threads AS thread ON thread.thread_id = turn.thread_id
        LEFT JOIN orchestration_v2_projection_threads AS root ON root.thread_id = json_extract(thread.payload_json, '$.lineage.rootThreadId')
        LEFT JOIN projection_projects AS project ON project.project_id = COALESCE(root.project_id, thread.project_id)
        WHERE turn.started_at >= ?
        """

    /// Every read throws when a column holds something else than expected; `row["id"]` would crash.
    private static func run(_ row: Row) throws -> WorkRun? {
        let provider: Provider? = switch try row.decode(String?.self, forColumn: "driver") {
        case "claudeAgent": .claude
        case "codex": .codex
        default: nil
        }
        guard let provider, let start = try date("start", row) else { return nil }
        let status = try row.decode(String.self, forColumn: "status"), end = try date("end", row)
        // Without an end it only counts while it says it runs: one cut off by a crash has neither.
        guard end != nil || status == "running" else { return nil }
        return try WorkRun(
            id: row.decode(forColumn: "id"), thread: row.decode(forColumn: "thread"), piece: row.decode(forColumn: "piece"), title: row.decode(forColumn: "title"),
            project: row.decode(String?.self, forColumn: "project"), provider: provider, start: start, end: end, isComplete: status == "completed", reported: reported(row)
        )
    }

    private static func reported(_ row: Row) throws -> Double? {
        func tokens(_ column: String) throws -> Int? { try row.decode(Double?.self, forColumn: column).flatMap { Int(exactly: $0.rounded()) } }
        guard let model = try row.decode(String?.self, forColumn: "model"), let input = try tokens("input"), let output = try tokens("output") else { return nil }
        let read = try tokens("cacheRead") ?? 0, write = try tokens("cacheWrite") ?? 0
        // Its input counts what came from the cache as well.
        return ListPrice.of(model: model).dollars(TokenCounts(input: max(0, input - read - write), output: output, cacheRead: read, cacheWrite: write))
    }

    private static func date(_ column: String, _ row: Row) throws -> Date? {
        try row.decode(String?.self, forColumn: column).flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    }
}
