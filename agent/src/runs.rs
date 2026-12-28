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

fn read(file: &Path, since: &str, changed: &str) -> rusqlite::Result<Vec<AgentRun>> {
    let db = Connection::open_with_flags(
        file,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )?;
    db.busy_timeout(Duration::from_secs(2))?;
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
/// which those that ended before `changed` are left out, so asking again costs little.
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
    match read(file, &since, &value("changed").unwrap_or_default()) {
        Ok(runs) => HttpResponse::ok_json(&serde_json::json!({ "runs": runs })),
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

    #[test]
    fn a_helper_counts_for_the_piece_it_was_started_for() {
        let file = database("piece", TABLES);
        let runs = read(&file, "2026-11-27T00:00:00Z", "").unwrap();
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
