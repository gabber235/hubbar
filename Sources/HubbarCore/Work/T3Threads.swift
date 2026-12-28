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
        try read(Self.query, [start.formatted(.iso8601)], Self.run)
    }

    /// What threads wait for now, each reason apart. A thread that works can wait as well.
    public func waiting() throws(Failure) -> [WaitingThread] { try read(Self.waits, [], Self.wait) }

    private func read<Value>(_ sql: String, _ arguments: StatementArguments, _ value: (Row) throws -> Value?) throws(Failure) -> [Value] {
        guard FileManager.default.fileExists(atPath: file.path) else { throw .notHere }
        var configuration = Configuration()
        configuration.readonly = true
        configuration.busyMode = .timeout(2)
        do {
            return try DatabaseQueue(path: file.path, configuration: configuration).read { db in
                try Row.fetchAll(db, sql: sql, arguments: arguments).compactMap(value)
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

    private static let waits = """
        WITH waits AS (
            SELECT session.thread_id, 'task' AS kind, NULL AS about, session.updated_at AS since
            FROM orchestration_v2_projection_provider_threads AS session, json_each(session.payload_json, '$.pendingBackgroundTasks') AS task
            WHERE json_extract(task.value, '$.awaited') = 1
            UNION ALL
            SELECT watcher.thread_id, CASE WHEN json_extract(pull.value, '$.watch.until') = 'merged' THEN 'merge' ELSE 'checks' END,
                   json_extract(pull.value, '$.repository') || '#' || json_extract(pull.value, '$.number'), json_extract(pull.value, '$.watch.startedAt')
            FROM orchestration_v2_projection_threads AS watcher, json_each(watcher.payload_json, '$.pullRequests') AS pull
            WHERE json_extract(pull.value, '$.watch.until') = 'merged' OR json_extract(pull.value, '$.watch.checksPending') = 1
            UNION ALL
            SELECT thread_id, 'helper', NULL, COALESCE(started_at, updated_at) FROM orchestration_v2_projection_subagents WHERE status = 'running'
        )
        SELECT waits.thread_id AS thread, COALESCE(root.thread_id, thread.thread_id) AS piece, COALESCE(root.title, thread.title) AS title, project.title AS project,
               session.driver AS driver, waits.kind AS kind, waits.about AS about, waits.since AS since
        FROM waits
        JOIN orchestration_v2_projection_threads AS thread ON thread.thread_id = waits.thread_id
        LEFT JOIN orchestration_v2_projection_threads AS root ON root.thread_id = json_extract(thread.payload_json, '$.lineage.rootThreadId')
        LEFT JOIN projection_projects AS project ON project.project_id = COALESCE(root.project_id, thread.project_id)
        LEFT JOIN orchestration_v2_projection_provider_threads AS session ON session.provider_thread_id = thread.active_provider_thread_id
        WHERE thread.deleted_at IS NULL AND thread.archived_at IS NULL
        """

    private static func wait(_ row: Row) throws -> WaitingThread? {
        try AgentWait(
            thread: row.decode(forColumn: "thread"), piece: row.decode(forColumn: "piece"), title: row.decode(forColumn: "title"), project: row.decode(forColumn: "project"),
            driver: row.decode(forColumn: "driver"), kind: row.decode(forColumn: "kind"), about: row.decode(forColumn: "about"), since: row.decode(forColumn: "since")
        ).waiting
    }

    /// Every read throws when a column holds something else than expected; `row["id"]` would crash.
    private static func run(_ row: Row) throws -> WorkRun? {
        try AgentTurn(
            id: row.decode(forColumn: "id"), thread: row.decode(forColumn: "thread"), piece: row.decode(forColumn: "piece"), title: row.decode(forColumn: "title"),
            project: row.decode(forColumn: "project"), driver: row.decode(forColumn: "driver"), model: row.decode(forColumn: "model"),
            status: row.decode(forColumn: "status"), start: row.decode(forColumn: "start"), end: row.decode(forColumn: "end"),
            input: row.decode(forColumn: "input"), output: row.decode(forColumn: "output"), cacheRead: row.decode(forColumn: "cacheRead"), cacheWrite: row.decode(forColumn: "cacheWrite")
        ).run
    }
}
