//! The runs of T3 Code's agents on this machine: what each was for, when it began and ended, and how
//! many tokens it reported. It reads no message, and never writes.
//!
//! This is T3 Code's own database and not something it promises to keep, so a question it can't
//! answer is an error with words and nothing else stops.

use crate::HttpResponse;
use rusqlite::{Connection, OpenFlags};
use serde::Serialize;
use std::path::Path;
use std::time::Duration;

/// As the database has it; what it means is up to who asks.
#[derive(Debug, Serialize, PartialEq)]
pub struct AgentRun {
    pub id: String,
    pub thread: String,
    /// The thread all of this started from: a helper works on the same piece.
    pub piece: String,
    pub title: String,
    pub project: Option<String>,
    pub driver: Option<String>,
    pub model: Option<String>,
    pub status: String,
    pub started_at: String,
    pub completed_at: Option<String>,
    pub input_tokens: Option<f64>,
    pub output_tokens: Option<f64>,
    pub cache_read_tokens: Option<f64>,
    pub cache_write_tokens: Option<f64>,
}

const QUERY: &str = "
    SELECT turn.provider_turn_id, turn.thread_id, COALESCE(root.thread_id, thread.thread_id), COALESCE(root.title, thread.title), project.title,
           json_extract(turn.payload_json, '$.nativeTurnRef.driver'), json_extract(turn.payload_json, '$.model'), turn.status, turn.started_at, turn.completed_at,
           json_extract(turn.payload_json, '$.turnTokenUsage.inputTokens'), json_extract(turn.payload_json, '$.turnTokenUsage.outputTokens'),
           json_extract(turn.payload_json, '$.turnTokenUsage.cachedInputTokens'), json_extract(turn.payload_json, '$.turnTokenUsage.cacheCreationTokens')
    FROM orchestration_v2_projection_provider_turns AS turn
    JOIN orchestration_v2_projection_threads AS thread ON thread.thread_id = turn.thread_id
    LEFT JOIN orchestration_v2_projection_threads AS root ON root.thread_id = json_extract(thread.payload_json, '$.lineage.rootThreadId')
    LEFT JOIN projection_projects AS project ON project.project_id = COALESCE(root.project_id, thread.project_id)
    WHERE turn.started_at >= ?1 AND (turn.completed_at IS NULL OR turn.completed_at >= ?2)";

/// One reason a thread goes on by itself later: a command it lets run, the checks or the merge of a
/// pull request, or a helper. A command itself is never told, since it can hold a secret.
#[derive(Debug, Serialize, PartialEq)]
pub struct AgentWait {
    pub thread: String,
    pub piece: String,
    pub title: String,
    pub project: Option<String>,
    pub driver: Option<String>,
    pub kind: String,
    /// Which pull request.
    pub about: Option<String>,
    pub since: String,
}

const WAITS: &str = "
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
    SELECT waits.thread_id, COALESCE(root.thread_id, thread.thread_id), COALESCE(root.title, thread.title), project.title, session.driver, waits.kind, waits.about, waits.since
    FROM waits
    JOIN orchestration_v2_projection_threads AS thread ON thread.thread_id = waits.thread_id
    LEFT JOIN orchestration_v2_projection_threads AS root ON root.thread_id = json_extract(thread.payload_json, '$.lineage.rootThreadId')
    LEFT JOIN projection_projects AS project ON project.project_id = COALESCE(root.project_id, thread.project_id)
    LEFT JOIN orchestration_v2_projection_provider_threads AS session ON session.provider_thread_id = thread.active_provider_thread_id
    WHERE thread.deleted_at IS NULL AND thread.archived_at IS NULL";

fn open(file: &Path) -> rusqlite::Result<Connection> {
    let db = Connection::open_with_flags(
        file,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )?;
    db.busy_timeout(Duration::from_secs(2))?;
    Ok(db)
}

fn read_waits(db: &Connection) -> rusqlite::Result<Vec<AgentWait>> {
    let mut statement = db.prepare(WAITS)?;
    let waits = statement.query_map([], |row| {
        Ok(AgentWait {
            thread: row.get(0)?,
            piece: row.get(1)?,
            title: row.get(2)?,
            project: row.get(3)?,
            driver: row.get(4)?,
            kind: row.get(5)?,
            about: row.get(6)?,
            since: row.get(7)?,
        })
    })?;
    waits.collect()
}

fn read(db: &Connection, since: &str, changed: &str) -> rusqlite::Result<Vec<AgentRun>> {
    let mut statement = db.prepare(QUERY)?;
    let runs = statement.query_map([since, changed], |row| {
        Ok(AgentRun {
            id: row.get(0)?,
            thread: row.get(1)?,
            piece: row.get(2)?,
            title: row.get(3)?,
            project: row.get(4)?,
            driver: row.get(5)?,
            model: row.get(6)?,
            status: row.get(7)?,
            started_at: row.get(8)?,
            completed_at: row.get(9)?,
            input_tokens: row.get(10)?,
            output_tokens: row.get(11)?,
            cache_read_tokens: row.get(12)?,
            cache_write_tokens: row.get(13)?,
        })
    })?;
    runs.collect()
}

/// Answers `/v1/runs?since=…&changed=…`, both as ISO 8601: the runs that began after `since`, of
/// which those that ended before `changed` are left out, so asking again costs little. `waiting` always
/// has everything that waits now.
pub fn answer(file: Option<&Path>, query: &str) -> HttpResponse {
    let value = |name: &str| {
        query
            .split('&')
            .filter_map(|pair| pair.split_once('='))
            .find(|(key, _)| *key == name)
            .map(|(_, value)| value.replace("%3A", ":"))
    };
    let Some(since) = value("since").filter(|text| !text.is_empty()) else {
        return HttpResponse::error(400, "Bad Request", "since is missing");
    };
    let Some(file) = file.filter(|file| file.exists()) else {
        return HttpResponse::error(404, "Not Found", "T3 Code keeps no threads here");
    };
    let changed = value("changed").unwrap_or_default();
    let told = open(file).and_then(|db| {
        let runs = read(&db, &since, &changed)?;
        // Without it only what waits goes missing.
        let waiting = read_waits(&db).unwrap_or_else(|error| {
            eprintln!("hubbar-node: what T3 Code's threads wait for can't be read: {error}");
            Vec::new()
        });
        Ok(serde_json::json!({ "runs": runs, "waiting": waiting }))
    });
    match told {
        Ok(told) => HttpResponse::ok_json(&told),
        Err(error) => {
            eprintln!("hubbar-node: T3 Code's threads can't be read: {error}");
            HttpResponse::error(
                500,
                "Internal Server Error",
                "T3 Code's threads can't be read",
            )
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn database(name: &str, sql: &str) -> PathBuf {
        let file =
            std::env::temp_dir().join(format!("hubbar-runs-{}-{name}.sqlite", std::process::id()));
        let _ = std::fs::remove_file(&file);
        Connection::open(&file).unwrap().execute_batch(sql).unwrap();
        file
    }

    const TABLES: &str = "
        CREATE TABLE orchestration_v2_projection_provider_turns (provider_turn_id TEXT, thread_id TEXT, status TEXT, started_at TEXT, completed_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, title TEXT, payload_json TEXT);
        CREATE TABLE projection_projects (project_id TEXT, title TEXT);
        INSERT INTO projection_projects VALUES ('p', 'Atlas');
        INSERT INTO orchestration_v2_projection_threads VALUES ('root', 'p', 'Offline mode', '{}'), ('child', NULL, 'Look into caches', '{\"lineage\":{\"rootThreadId\":\"root\"}}');
        INSERT INTO orchestration_v2_projection_provider_turns VALUES
          ('1', 'root', 'completed', '2026-11-28T08:00:00.000Z', '2026-11-28T08:10:00.000Z', '{\"model\":\"m\",\"nativeTurnRef\":{\"driver\":\"claudeAgent\"},\"turnTokenUsage\":{\"inputTokens\":1000,\"outputTokens\":10}}'),
          ('2', 'child', 'running', '2026-11-28T08:05:00.000Z', NULL, '{\"nativeTurnRef\":{\"driver\":\"codex\"}}'),
          ('3', 'root', 'completed', '2026-11-20T08:00:00.000Z', '2026-11-20T08:10:00.000Z', '{}');";

    /// What only waits: not a server nobody waits for, a pull request whose checks are done, a helper
    /// that is done, or an archived thread.
    const WAITING: &str = "
        ALTER TABLE orchestration_v2_projection_threads ADD COLUMN active_provider_thread_id TEXT;
        ALTER TABLE orchestration_v2_projection_threads ADD COLUMN archived_at TEXT;
        ALTER TABLE orchestration_v2_projection_threads ADD COLUMN deleted_at TEXT;
        CREATE TABLE orchestration_v2_projection_provider_threads (provider_thread_id TEXT, thread_id TEXT, driver TEXT, updated_at TEXT, payload_json TEXT);
        CREATE TABLE orchestration_v2_projection_subagents (thread_id TEXT, status TEXT, started_at TEXT, updated_at TEXT);
        UPDATE orchestration_v2_projection_threads SET active_provider_thread_id = 's-' || thread_id;
        UPDATE orchestration_v2_projection_threads SET payload_json = '{\"pullRequests\":[
          {\"repository\":\"studio/atlas\",\"number\":41,\"watch\":{\"startedAt\":\"2026-11-28T08:00:00.000Z\",\"checksPending\":true}},
          {\"repository\":\"studio/atlas\",\"number\":42,\"watch\":{\"startedAt\":\"2026-11-28T08:00:00.000Z\",\"checksPending\":false,\"until\":\"merged\"}},
          {\"repository\":\"studio/atlas\",\"number\":43,\"watch\":{\"startedAt\":\"2026-11-28T08:00:00.000Z\",\"checksPending\":false}},
          {\"repository\":\"studio/atlas\",\"number\":44}]}' WHERE thread_id = 'root';
        INSERT INTO orchestration_v2_projection_threads VALUES ('old', 'p', 'Old', '{}', 's-old', '2026-11-01T08:00:00.000Z', NULL);
        INSERT INTO orchestration_v2_projection_provider_threads VALUES
          ('s-root', 'root', 'claudeAgent', '2026-11-28T08:00:00.000Z', '{\"pendingBackgroundTasks\":[{\"taskId\":\"server\",\"awaited\":null}]}'),
          ('s-child', 'child', 'claudeAgent', '2026-11-28T08:00:00.000Z', '{\"pendingBackgroundTasks\":[{\"taskId\":\"tests\",\"awaited\":true}]}'),
          ('s-old', 'old', 'claudeAgent', '2026-11-28T08:00:00.000Z', '{\"pendingBackgroundTasks\":[{\"taskId\":\"tests\",\"awaited\":true}]}');
        INSERT INTO orchestration_v2_projection_subagents VALUES ('root', 'running', '2026-11-28T08:00:00.000Z', '2026-11-28T08:00:00.000Z'), ('root', 'completed', NULL, '2026-11-28T08:00:00.000Z');";

    #[test]
    fn a_helper_counts_for_the_piece_it_was_started_for() {
        let file = database("piece", TABLES);
        let runs = read(&open(&file).unwrap(), "2026-11-27T00:00:00Z", "").unwrap();
        std::fs::remove_file(&file).unwrap();
        let told: Vec<_> = runs
            .iter()
            .map(|run| {
                (
                    run.id.as_str(),
                    run.piece.as_str(),
                    run.title.as_str(),
                    run.project.as_deref(),
                )
            })
            .collect();
        assert_eq!(
            told,
            [
                ("1", "root", "Offline mode", Some("Atlas")),
                ("2", "root", "Offline mode", Some("Atlas"))
            ]
        );
        assert_eq!(
            (runs[0].input_tokens, runs[0].cache_read_tokens),
            (Some(1000.0), None)
        );
    }

    #[test]
    fn a_thread_waits_for_a_command_a_pull_request_or_a_helper() {
        let file = database("waits", TABLES);
        let db = Connection::open(&file).unwrap();
        db.execute_batch(WAITING).unwrap();
        let waits = read_waits(&db).unwrap();
        drop(db);
        std::fs::remove_file(&file).unwrap();
        let mut told: Vec<_> = waits
            .iter()
            .map(|wait| {
                (
                    wait.kind.as_str(),
                    wait.thread.as_str(),
                    wait.piece.as_str(),
                    wait.about.as_deref(),
                )
            })
            .collect();
        told.sort_unstable();
        assert_eq!(
            told,
            [
                ("checks", "root", "root", Some("studio/atlas#41")),
                ("helper", "root", "root", None),
                ("merge", "root", "root", Some("studio/atlas#42")),
                ("task", "child", "root", None),
            ]
        );
        assert!(waits
            .iter()
            .all(|wait| wait.driver.as_deref() == Some("claudeAgent")));
    }

    #[test]
    fn asking_again_brings_what_runs_and_what_ended_since() {
        let file = database("again", TABLES);
        let answered = answer(
            Some(&file),
            "since=2026-11-01T00%3A00%3A00Z&changed=2026-11-28T09:00:00Z",
        );
        std::fs::remove_file(&file).unwrap();
        let body: serde_json::Value = serde_json::from_str(&answered.body).unwrap();
        let ids: Vec<_> = body["runs"]
            .as_array()
            .unwrap()
            .iter()
            .map(|run| run["id"].as_str().unwrap())
            .collect();
        assert_eq!((answered.status, ids), (200, vec!["2"]));
    }

    #[test]
    fn no_database_another_one_and_a_wrong_question_are_told_apart() {
        let other = database("other", "CREATE TABLE something (id TEXT);");
        assert_eq!(answer(None, "since=2026").status, 404);
        assert_eq!(
            answer(Some(Path::new("/nowhere/t3.sqlite")), "since=2026").status,
            404
        );
        assert_eq!(answer(Some(&other), "since=2026").status, 500);
        assert_eq!(answer(Some(&other), "").status, 400);
        std::fs::remove_file(&other).unwrap();
    }
}
