//! Every request the agents on this machine made, with its tokens as they are charged: what was new,
//! what came from the cache, what was written to it and what came out.
//!
//! Claude Code and Codex write each request in their own logs the moment it is done. Those logs hold
//! whole conversations, so only the lines that count tokens are looked at, and of those only the
//! counts, times and ids. Where each file was left is remembered, so after the first time only what
//! was added is read. T3 Code knows which of its threads a session belongs to.

use crate::{now_unix, HttpResponse};
use memchr::memmem;
use rusqlite::{params, Connection, OpenFlags, OptionalExtension};
use serde::Deserialize;
use std::fs::{self, File};
use std::io::{BufRead, BufReader, Seek, SeekFrom};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::time::Duration;

/// How long a request is kept, a little longer than hubbar looks back.
pub const KEPT_SECONDS: f64 = 22.0 * 86_400.0;
/// So many are told at a time, and the rest when asked again.
const MOST_TOLD: usize = 20_000;
/// T3 Code writes a turn down a little after the log does.
const LINK_OVERLAP: f64 = 900.0;

const TABLES: &str = "
    CREATE TABLE IF NOT EXISTS meta (name TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
    CREATE TABLE IF NOT EXISTS file (
        path TEXT PRIMARY KEY, inode INTEGER NOT NULL, offset INTEGER NOT NULL,
        session TEXT, model TEXT, total INTEGER NOT NULL, generation INTEGER NOT NULL
    ) WITHOUT ROWID;
    CREATE TABLE IF NOT EXISTS session (name TEXT PRIMARY KEY, parent TEXT, thread TEXT) WITHOUT ROWID;
    CREATE TABLE IF NOT EXISTS request (
        id INTEGER PRIMARY KEY AUTOINCREMENT, key TEXT NOT NULL UNIQUE, changed INTEGER NOT NULL,
        at REAL NOT NULL, session TEXT NOT NULL, helper INTEGER NOT NULL, model TEXT NOT NULL,
        input INTEGER NOT NULL, output INTEGER NOT NULL, cache_read INTEGER NOT NULL,
        cache_write INTEGER NOT NULL, cache_write_hour INTEGER NOT NULL,
        fast INTEGER NOT NULL, searches INTEGER NOT NULL, reply TEXT
    );
    CREATE INDEX IF NOT EXISTS request_changed ON request (changed);
    CREATE INDEX IF NOT EXISTS request_session ON request (session);
    CREATE INDEX IF NOT EXISTS request_reply ON request (reply);
    CREATE INDEX IF NOT EXISTS request_at ON request (at);";

/// The agents' own folders, and T3 Code's database.
pub struct Places {
    pub claude: PathBuf,
    pub codex: PathBuf,
    pub threads: PathBuf,
}

impl Places {
    pub fn of(home: &Path) -> Self {
        Places {
            claude: home.join(".claude/projects"),
            codex: home.join(".codex/sessions"),
            threads: home.join(".t3/userdata/statev2.sqlite"),
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Client {
    Claude,
    Codex,
}

/// One request as its log tells it. What was new never counts what came from or went to the cache.
#[derive(Debug, PartialEq)]
struct Request {
    key: String,
    at: f64,
    session: String,
    helper: bool,
    model: String,
    input: i64,
    output: i64,
    cache_read: i64,
    cache_write: i64,
    /// The part of `cache_write` that is kept for an hour, which costs more.
    cache_write_hour: i64,
    fast: bool,
    searches: i64,
    /// The id of the reply's last line, by which T3 Code remembers a turn.
    reply: Option<String>,
}

/// Where a file was left, and what the lines before it said about those after.
#[derive(Debug, Default)]
struct Cursor {
    inode: i64,
    offset: i64,
    session: Option<String>,
    model: Option<String>,
    total: i64,
    generation: i64,
}

pub struct RequestLog {
    db: Connection,
    linked: f64,
}

impl RequestLog {
    pub fn open(file: &Path) -> rusqlite::Result<Self> {
        if let Some(folder) = file.parent() {
            // When this fails, opening says so.
            let _ = fs::create_dir_all(folder);
        }
        let db = Connection::open(file)?;
        db.busy_timeout(Duration::from_secs(5))?;
        db.pragma_update(None, "journal_mode", "WAL")?;
        db.pragma_update(None, "synchronous", "NORMAL")?;
        db.execute_batch(TABLES)?;
        // Who asked before can tell by this that it was all started over.
        db.execute(
            "INSERT OR IGNORE INTO meta VALUES ('log', ?1)",
            [format!("{:.6}", now_unix())],
        )?;
        db.execute("INSERT OR IGNORE INTO meta VALUES ('changed', '0')", [])?;
        let gone: Vec<String> = db
            .prepare("SELECT path FROM file")?
            .query_map([], |row| row.get(0))?
            .filter(|path| !path.as_ref().is_ok_and(|path| Path::new(path).exists()))
            .collect::<rusqlite::Result<_>>()?;
        for path in gone {
            db.execute("DELETE FROM file WHERE path = ?1", [path])?;
        }
        Ok(RequestLog { db, linked: 0.0 })
    }

    /// Reads what was added since the last time, and forgets what is too old.
    pub fn update(&mut self, places: &Places, now: f64) -> rusqlite::Result<()> {
        let since = now - KEPT_SECONDS;
        self.read_logs(&places.claude, Client::Claude, since)?;
        self.read_logs(&places.codex, Client::Codex, since)?;
        if places.threads.exists() {
            self.link(&places.threads, since, now)?;
        }
        self.db
            .execute("DELETE FROM request WHERE at < ?1", [since])?;
        self.db
            .execute("INSERT OR IGNORE INTO meta VALUES ('complete', '1')", [])?;
        Ok(())
    }

    fn read_logs(&mut self, root: &Path, client: Client, since: f64) -> rusqlite::Result<()> {
        let mut files = Vec::new();
        find_logs(root, since, &mut files);
        // The oldest first: a session that was copied from another repeats its requests, and they
        // belong to the one that made them.
        files.sort_by_key(|(_, about)| about.created().or_else(|_| about.modified()).ok());
        for (path, about) in files {
            self.read_log(&path, &about, client, since)?;
        }
        Ok(())
    }

    fn read_log(
        &mut self,
        path: &Path,
        about: &fs::Metadata,
        client: Client,
        since: f64,
    ) -> rusqlite::Result<()> {
        let name = path.to_string_lossy();
        let inode = about.ino() as i64;
        let known = self
            .db
            .prepare_cached(
                "SELECT inode, offset, session, model, total, generation FROM file WHERE path = ?1",
            )?
            .query_row([&name], |row| {
                Ok(Cursor {
                    inode: row.get(0)?,
                    offset: row.get(1)?,
                    session: row.get(2)?,
                    model: row.get(3)?,
                    total: row.get(4)?,
                    generation: row.get(5)?,
                })
            })
            .optional()?;
        let mut cursor = match known {
            Some(cursor) if cursor.inode == inode && cursor.offset <= about.len() as i64 => cursor,
            // Another file under the same name, or one that was cut short.
            _ => Cursor {
                inode,
                ..Cursor::default()
            },
        };
        if cursor.offset == about.len() as i64 {
            return Ok(());
        }
        // One that is gone or can't be read says nothing, and the others still do.
        let Ok(mut file) = File::open(path) else {
            return Ok(());
        };
        if file.seek(SeekFrom::Start(cursor.offset as u64)).is_err() {
            return Ok(());
        }

        let transaction = self.db.transaction()?;
        let mut changed = last_change(&transaction)?;
        let mut reader = BufReader::with_capacity(1 << 20, file);
        let mut line = Vec::new();
        loop {
            line.clear();
            // A line without an end is still being written, and is read whole the next time.
            match reader.read_until(b'\n', &mut line) {
                Ok(read) if read > 0 && line.ends_with(b"\n") => cursor.offset += read as i64,
                _ => break,
            }
            let request = match client {
                Client::Claude => claude_request(&line),
                Client::Codex => match codex_line(&line, &mut cursor) {
                    CodexNews::Session { name, parent } => {
                        transaction.execute(
                            "INSERT INTO session (name, parent) VALUES (?1, ?2) ON CONFLICT DO UPDATE SET parent = excluded.parent",
                            params![name, parent],
                        )?;
                        None
                    }
                    CodexNews::Request(request) => Some(request),
                    CodexNews::Nothing => None,
                },
            };
            if let Some(request) = request.filter(|request| request.at >= since) {
                changed += 1;
                keep(&transaction, &request, changed)?;
            }
        }
        transaction.execute(
            "INSERT OR REPLACE INTO file VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![
                name,
                cursor.inode,
                cursor.offset,
                cursor.session,
                cursor.model,
                cursor.total,
                cursor.generation
            ],
        )?;
        set_last_change(&transaction, changed)?;
        transaction.commit()
    }

    /// Finds the thread of each session. T3 Code keeps only the newest session of a thread, but it
    /// remembers each turn by its last reply, and the log tells which session that reply was in.
    fn link(&mut self, threads: &Path, since: f64, now: f64) -> rusqlite::Result<()> {
        let turns = {
            let db = Connection::open_with_flags(
                threads,
                OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
            )?;
            db.busy_timeout(Duration::from_secs(2))?;
            let mut statement = db.prepare(
                "SELECT turn.thread_id, json_extract(turn.payload_json, '$.nativeTurnRef.nativeId'), json_extract(session.payload_json, '$.nativeThreadRef.nativeId')
                 FROM orchestration_v2_projection_provider_turns AS turn
                 LEFT JOIN orchestration_v2_projection_provider_threads AS session ON session.provider_thread_id = turn.provider_thread_id
                 WHERE turn.started_at >= strftime('%Y-%m-%dT%H:%M:%SZ', ?1, 'unixepoch')
                   AND (turn.completed_at IS NULL OR turn.completed_at >= strftime('%Y-%m-%dT%H:%M:%SZ', ?2, 'unixepoch'))",
            )?;
            let turns = statement.query_map([since, self.linked.max(since)], |row| {
                Ok((
                    row.get::<_, String>(0)?,
                    row.get::<_, Option<String>>(1)?,
                    row.get::<_, Option<String>>(2)?,
                ))
            })?;
            turns.collect::<rusqlite::Result<Vec<_>>>()?
        };

        let transaction = self.db.transaction()?;
        let mut changed = last_change(&transaction)?;
        for (thread, reply, newest) in turns {
            let replied: Option<String> = match reply {
                Some(reply) => transaction
                    .prepare_cached("SELECT session FROM request WHERE reply = ?1")?
                    .query_row([reply], |row| row.get(0))
                    .optional()?,
                None => None,
            };
            for session in [newest, replied].into_iter().flatten() {
                let linked = transaction
                    .prepare_cached("INSERT INTO session (name, thread) VALUES (?1, ?2) ON CONFLICT DO UPDATE SET thread = excluded.thread WHERE thread IS NULL")?
                    .execute(params![session, thread])?;
                if linked == 0 {
                    continue;
                }
                // They are told again, now with their thread. So are those of its helpers.
                let told: Vec<i64> = transaction
                    .prepare_cached("SELECT id FROM request WHERE session = ?1 OR session IN (SELECT name FROM session WHERE parent = ?1)")?
                    .query_map([&session], |row| row.get(0))?
                    .collect::<rusqlite::Result<_>>()?;
                for id in told {
                    changed += 1;
                    transaction
                        .prepare_cached("UPDATE request SET changed = ?1 WHERE id = ?2")?
                        .execute([changed, id])?;
                }
            }
        }
        set_last_change(&transaction, changed)?;
        transaction.commit()?;
        self.linked = now - LINK_OVERLAP;
        Ok(())
    }
}

fn last_change(db: &Connection) -> rusqlite::Result<i64> {
    db.query_row(
        "SELECT CAST(value AS INTEGER) FROM meta WHERE name = 'changed'",
        [],
        |row| row.get(0),
    )
}

fn set_last_change(db: &Connection, changed: i64) -> rusqlite::Result<()> {
    db.execute(
        "UPDATE meta SET value = ?1 WHERE name = 'changed'",
        [changed.to_string()],
    )?;
    Ok(())
}

/// A reply is written line by line and each line repeats its tokens, so the last one counts. A session
/// that was copied from another repeats its replies too, and those stay with the first. Only the
/// copy may have the whole of one that was cut off.
fn keep(db: &Connection, request: &Request, changed: i64) -> rusqlite::Result<()> {
    db.prepare_cached(
        "INSERT INTO request (key, changed, at, session, helper, model, input, output, cache_read, cache_write, cache_write_hour, fast, searches, reply)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)
         ON CONFLICT (key) DO UPDATE SET changed = excluded.changed, input = excluded.input, output = excluded.output, cache_read = excluded.cache_read,
             cache_write = excluded.cache_write, cache_write_hour = excluded.cache_write_hour, fast = excluded.fast, searches = excluded.searches, reply = excluded.reply
         WHERE session = excluded.session OR output < excluded.output",
    )?
    .execute(params![
        request.key,
        changed,
        request.at,
        request.session,
        request.helper,
        request.model,
        request.input,
        request.output,
        request.cache_read,
        request.cache_write,
        request.cache_write_hour,
        request.fast,
        request.searches,
        request.reply
    ])?;
    Ok(())
}

/// The logs that were written to since a moment. Links are not followed.
fn find_logs(folder: &Path, since: f64, found: &mut Vec<(PathBuf, fs::Metadata)>) {
    let Ok(entries) = fs::read_dir(folder) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        match entry.file_type() {
            Ok(kind) if kind.is_dir() => find_logs(&path, since, found),
            Ok(kind) if kind.is_file() && path.extension().is_some_and(|end| end == "jsonl") => {
                if let Ok(about) = entry.metadata() {
                    if about.mtime() as f64 >= since {
                        found.push((path, about));
                    }
                }
            }
            _ => {}
        }
    }
}

// What the logs look like. Nothing else of a line is kept, not even while it is read.

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct ClaudeLine {
    #[serde(rename = "type")]
    kind: String,
    timestamp: String,
    uuid: Option<String>,
    session_id: Option<String>,
    agent_id: Option<String>,
    #[serde(default)]
    is_sidechain: bool,
    message: ClaudeMessage,
}

#[derive(Deserialize)]
struct ClaudeMessage {
    id: String,
    model: String,
    usage: ClaudeUsage,
}

#[derive(Deserialize)]
struct ClaudeUsage {
    input_tokens: i64,
    output_tokens: i64,
    cache_read_input_tokens: Option<i64>,
    cache_creation_input_tokens: Option<i64>,
    cache_creation: Option<ClaudeCacheWrites>,
    speed: Option<String>,
    server_tool_use: Option<ClaudeServerTools>,
}

#[derive(Deserialize)]
struct ClaudeCacheWrites {
    ephemeral_1h_input_tokens: Option<i64>,
}

#[derive(Deserialize)]
struct ClaudeServerTools {
    web_search_requests: Option<i64>,
}

fn claude_request(line: &[u8]) -> Option<Request> {
    memmem::find(line, b"\"usage\"")?;
    let line: ClaudeLine = serde_json::from_slice(line).ok()?;
    if line.kind != "assistant" || line.message.model == "<synthetic>" {
        return None;
    }
    let usage = line.message.usage;
    Some(Request {
        key: format!("claude:{}", line.message.id),
        at: unix_time(&line.timestamp)?,
        session: line.session_id?,
        helper: line.is_sidechain || line.agent_id.is_some(),
        model: line.message.model,
        input: usage.input_tokens,
        output: usage.output_tokens,
        cache_read: usage.cache_read_input_tokens.unwrap_or(0),
        cache_write: usage.cache_creation_input_tokens.unwrap_or(0),
        cache_write_hour: usage
            .cache_creation
            .and_then(|writes| writes.ephemeral_1h_input_tokens)
            .unwrap_or(0),
        fast: usage.speed.as_deref() == Some("fast"),
        searches: usage
            .server_tool_use
            .and_then(|tools| tools.web_search_requests)
            .unwrap_or(0),
        reply: line.uuid,
    })
}

#[derive(Deserialize)]
struct CodexLine {
    #[serde(rename = "type")]
    kind: String,
    timestamp: String,
    payload: CodexPayload,
}

#[derive(Deserialize)]
struct CodexPayload {
    #[serde(rename = "type")]
    kind: Option<String>,
    id: Option<String>,
    session_id: Option<String>,
    parent_thread_id: Option<String>,
    model: Option<String>,
    info: Option<CodexInfo>,
}

#[derive(Deserialize)]
struct CodexInfo {
    total_token_usage: CodexUsage,
    last_token_usage: CodexUsage,
}

#[derive(Deserialize)]
struct CodexUsage {
    input_tokens: i64,
    cached_input_tokens: i64,
    cache_write_input_tokens: Option<i64>,
    output_tokens: i64,
    total_tokens: i64,
}

enum CodexNews {
    Session {
        name: String,
        parent: Option<String>,
    },
    Request(Request),
    Nothing,
}

fn codex_line(line: &[u8], cursor: &mut Cursor) -> CodexNews {
    // Each of these names stands near the start of its line, and a conversation never does.
    let start = &line[..line.len().min(400)];
    if ["\"token_count\"", "\"turn_context\"", "\"session_meta\""]
        .iter()
        .all(|name| memmem::find(start, name.as_bytes()).is_none())
    {
        return CodexNews::Nothing;
    }
    let Ok(line) = serde_json::from_slice::<CodexLine>(line) else {
        return CodexNews::Nothing;
    };
    let payload = line.payload;
    match (line.kind.as_str(), payload.kind.as_deref()) {
        // One copied from another session repeats that session's own beginning after this.
        ("session_meta", _) if cursor.session.is_none() => {
            let Some(name) = payload.id else {
                return CodexNews::Nothing;
            };
            cursor.session = Some(name.clone());
            // A helper of a helper names the one it all started from as its session.
            let parent = [payload.session_id, payload.parent_thread_id]
                .into_iter()
                .flatten()
                .find(|parent| *parent != name);
            CodexNews::Session { name, parent }
        }
        ("turn_context", _) => {
            cursor.model = payload.model.or(cursor.model.take());
            CodexNews::Nothing
        }
        ("event_msg", Some("token_count")) => {
            let (Some(info), Some(session), Some(model), Some(at)) = (
                payload.info,
                &cursor.session,
                &cursor.model,
                unix_time(&line.timestamp),
            ) else {
                return CodexNews::Nothing;
            };
            // It repeats the count now and then. Only when it moved was there a request.
            let total = info.total_token_usage.total_tokens;
            if total == cursor.total || total <= 0 {
                return CodexNews::Nothing;
            }
            if total < cursor.total {
                cursor.generation += 1;
            }
            cursor.total = total;
            let usage = info.last_token_usage;
            let write = usage.cache_write_input_tokens.unwrap_or(0);
            CodexNews::Request(Request {
                key: format!("codex:{session}:{}:{total}", cursor.generation),
                at,
                session: session.clone(),
                helper: false,
                model: model.clone(),
                // Codex counts what came from the cache as input too.
                input: (usage.input_tokens - usage.cached_input_tokens - write).max(0),
                output: usage.output_tokens,
                cache_read: usage.cached_input_tokens,
                cache_write: write,
                cache_write_hour: 0,
                fast: false,
                searches: 0,
                reply: None,
            })
        }
        _ => CodexNews::Nothing,
    }
}

/// "2026-11-28T08:00:00.123Z" as seconds since 1970. Both agents write their times like this.
fn unix_time(text: &str) -> Option<f64> {
    let text = text.strip_suffix('Z')?;
    let (date, time) = text.split_once('T')?;
    let mut date = date.splitn(3, '-').map(|part| part.parse::<i64>().ok());
    let (year, month, day) = (date.next()??, date.next()??, date.next()??);
    let mut time = time.splitn(3, ':');
    let hour: i64 = time.next()?.parse().ok()?;
    let minute: i64 = time.next()?.parse().ok()?;
    let second: f64 = time.next()?.parse().ok()?;
    // Counted from March, the day a year has more comes last.
    let (year, month) = if month > 2 {
        (year, month - 3)
    } else {
        (year - 1, month + 9)
    };
    let days =
        365 * year + year / 4 - year / 100 + year / 400 + (153 * month + 2) / 5 + day - 719_469;
    Some((days * 86_400 + hour * 3600 + minute * 60) as f64 + second)
}

/// Answers `/v1/requests?since=…&after=…`: the requests made after `since`, in seconds since 1970, that
/// are new or changed after the number `after`, which is `last` of the answer before. `log` is
/// another one when everything was started over, and `complete` false while it reads for the first time.
///
/// Each request is `[id, time, model, thread, helper, input, output, cache read, cache write, of which
/// for an hour, fast, web searches]`, with the model and the thread as places in `models` and
/// `threads`. Without a known thread that is null.
pub fn answer(file: Option<&Path>, query: &str) -> HttpResponse {
    let value = |name: &str| {
        query
            .split('&')
            .filter_map(|pair| pair.split_once('='))
            .find(|(key, _)| *key == name)
            .and_then(|(_, value)| value.parse::<f64>().ok())
    };
    let Some(since) = value("since") else {
        return HttpResponse::error(400, "Bad Request", "since is missing");
    };
    let Some(file) = file.filter(|file| file.exists()) else {
        return HttpResponse::error(404, "Not Found", "No requests are kept here");
    };
    match told(file, since, value("after").unwrap_or(0.0) as i64) {
        Ok(told) => HttpResponse::ok_json(&told),
        Err(error) => {
            eprintln!("hubbar-node: the requests can't be read: {error}");
            HttpResponse::error(500, "Internal Server Error", "The requests can't be read")
        }
    }
}

fn told(file: &Path, since: f64, after: i64) -> rusqlite::Result<serde_json::Value> {
    let db = Connection::open_with_flags(
        file,
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )?;
    db.busy_timeout(Duration::from_secs(2))?;
    let meta = |name: &str| -> rusqlite::Result<Option<String>> {
        db.query_row("SELECT value FROM meta WHERE name = ?1", [name], |row| {
            row.get(0)
        })
        .optional()
    };
    let mut statement = db.prepare(
        "SELECT request.id, request.changed, request.at, request.model, COALESCE(session.thread, parent.thread), request.helper OR session.parent IS NOT NULL,
                request.input, request.output, request.cache_read, request.cache_write, request.cache_write_hour, request.fast, request.searches
         FROM request
         LEFT JOIN session ON session.name = request.session
         LEFT JOIN session AS parent ON parent.name = session.parent
         WHERE request.changed > ?1 AND request.at >= ?2 ORDER BY request.changed LIMIT ?3",
    )?;
    let mut rows = statement.query(params![after, since, MOST_TOLD as i64])?;
    let (mut models, mut threads) = (Names::default(), Names::default());
    let (mut requests, mut last) = (Vec::new(), after);
    while let Some(row) = rows.next()? {
        last = row.get(1)?;
        let thread: Option<String> = row.get(4)?;
        requests.push(serde_json::json!([
            row.get::<_, i64>(0)?,
            row.get::<_, f64>(2)?,
            models.place(row.get(3)?),
            thread.map(|thread| threads.place(thread)),
            row.get::<_, i64>(5)?,
            row.get::<_, i64>(6)?,
            row.get::<_, i64>(7)?,
            row.get::<_, i64>(8)?,
            row.get::<_, i64>(9)?,
            row.get::<_, i64>(10)?,
            row.get::<_, i64>(11)?,
            row.get::<_, i64>(12)?,
        ]));
    }
    Ok(serde_json::json!({
        "log": meta("log")?,
        "complete": meta("complete")?.is_some(),
        "last": last,
        "more": requests.len() == MOST_TOLD,
        "models": models.names,
        "threads": threads.names,
        "requests": requests,
    }))
}

/// Names that come back often, each told once.
#[derive(Default)]
struct Names {
    names: Vec<String>,
    known: std::collections::HashMap<String, usize>,
}

impl Names {
    fn place(&mut self, name: String) -> usize {
        *self.known.entry(name).or_insert_with_key(|name| {
            self.names.push(name.clone());
            self.names.len() - 1
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    const NOW: f64 = 1_795_939_200.0; // 2026-11-29T08:00:00Z

    /// A home of its own for each test, gone when the test is done.
    struct Home(PathBuf);

    impl Home {
        fn new(name: &str) -> Self {
            let folder =
                std::env::temp_dir().join(format!("hubbar-requests-{}-{name}", std::process::id()));
            let _ = fs::remove_dir_all(&folder);
            fs::create_dir_all(&folder).unwrap();
            Home(folder)
        }

        fn add(&self, file: &str, text: &str) {
            let path = self.0.join(file);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            let mut file = fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(path)
                .unwrap();
            file.write_all(text.as_bytes()).unwrap();
        }

        fn threads(&self, turns: &str) {
            let file = Places::of(&self.0).threads;
            fs::create_dir_all(file.parent().unwrap()).unwrap();
            Connection::open(file).unwrap().execute_batch(&format!("
                CREATE TABLE IF NOT EXISTS orchestration_v2_projection_provider_turns (thread_id TEXT, provider_thread_id TEXT, started_at TEXT, completed_at TEXT, payload_json TEXT);
                CREATE TABLE IF NOT EXISTS orchestration_v2_projection_provider_threads (provider_thread_id TEXT, payload_json TEXT);
                {turns}")).unwrap();
        }

        fn kept(&self) -> PathBuf {
            self.0.join("kept/requests.sqlite")
        }

        fn update(&self, log: &mut RequestLog) {
            log.update(&Places::of(&self.0), NOW).unwrap();
        }

        fn told(&self, after: i64) -> serde_json::Value {
            told(&self.kept(), 0.0, after).unwrap()
        }
    }

    impl Drop for Home {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn claude(message: &str, line: &str, session: &str, output: i64, more: &str) -> String {
        format!(
            r#"{{"type":"assistant","timestamp":"2026-11-28T08:00:00.500Z","uuid":"{line}","sessionId":"{session}",{more}"message":{{"id":"{message}","model":"claude-opus-5-6","content":[{{"type":"text","text":"never kept"}}],"usage":{{"input_tokens":3,"output_tokens":{output},"cache_read_input_tokens":1000,"cache_creation_input_tokens":200,"cache_creation":{{"ephemeral_1h_input_tokens":150,"ephemeral_5m_input_tokens":50}},"speed":"standard","server_tool_use":{{"web_search_requests":2}}}}}}}}
"#
        )
    }

    fn codex(kind: &str, payload: &str) -> String {
        format!(
            "{{\"timestamp\":\"2026-11-28T08:00:00.000Z\",\"type\":\"{kind}\",\"payload\":{payload}}}\n"
        )
    }

    fn count(total: i64, input: i64, cached: i64, output: i64) -> String {
        codex(
            "event_msg",
            &format!(
                r#"{{"type":"token_count","info":{{"total_token_usage":{{"input_tokens":0,"cached_input_tokens":0,"output_tokens":0,"total_tokens":{total}}},"last_token_usage":{{"input_tokens":{input},"cached_input_tokens":{cached},"output_tokens":{output},"total_tokens":{}}}}}}}"#,
                input + output
            ),
        )
    }

    #[test]
    fn times_are_read_as_written() {
        assert_eq!(unix_time("1970-01-01T00:00:00.000Z"), Some(0.0));
        assert_eq!(
            unix_time("2024-02-29T12:30:15.250Z"),
            Some(1_709_209_815.25)
        );
        assert_eq!(unix_time("2026-11-29T08:00:00Z"), Some(NOW));
        assert_eq!(unix_time("yesterday"), None);
    }

    #[test]
    fn a_reply_over_several_lines_is_one_request_with_its_last_count() {
        let home = Home::new("reply");
        home.add(
            ".claude/projects/a/s1.jsonl",
            &(claude("m1", "l1", "s1", 5, "") + &claude("m1", "l2", "s1", 40, "")),
        );
        let mut log = RequestLog::open(&home.kept()).unwrap();
        home.update(&mut log);
        let told = home.told(0);
        assert_eq!(told["models"], serde_json::json!(["claude-opus-5-6"]));
        assert_eq!(told["complete"], true);
        assert_eq!(
            told["requests"],
            serde_json::json!([[1, 1_795_852_800.5, 0, null, 0, 3, 40, 1000, 200, 150, 0, 2]])
        );
    }

    #[test]
    fn only_what_was_added_is_read_and_half_a_line_waits() {
        let home = Home::new("added");
        let (file, next) = (
            ".claude/projects/a/s1.jsonl",
            claude("m2", "l2", "s1", 7, ""),
        );
        home.add(file, &(claude("m1", "l1", "s1", 5, "") + &next[..60]));
        let mut log = RequestLog::open(&home.kept()).unwrap();
        home.update(&mut log);
        let first = home.told(0);
        assert_eq!(first["requests"].as_array().unwrap().len(), 1);

        // Also when it was started again in between.
        drop(log);
        let mut log = RequestLog::open(&home.kept()).unwrap();
        home.add(file, &next[60..]);
        home.update(&mut log);
        let then = home.told(first["last"].as_i64().unwrap());
        assert_eq!(then["log"], first["log"]);
        assert_eq!(then["requests"].as_array().unwrap().len(), 1);
        assert_eq!(then["requests"][0][6], 7);
        assert!(home.told(then["last"].as_i64().unwrap())["requests"]
            .as_array()
            .unwrap()
            .is_empty());
    }

    #[test]
    fn every_session_of_a_thread_finds_it_by_its_last_reply() {
        let home = Home::new("thread");
        home.add(
            ".claude/projects/a/old.jsonl",
            &claude("m1", "l1", "old", 5, ""),
        );
        home.add(
            ".claude/projects/a/old/subagents/agent-x.jsonl",
            &claude("m2", "l2", "old", 6, r#""isSidechain":true,"agentId":"x","#),
        );
        home.add(
            ".claude/projects/a/new.jsonl",
            &claude("m3", "l3", "new", 7, ""),
        );
        home.add(
            ".claude/projects/a/other.jsonl",
            &claude("m4", "l4", "other", 8, ""),
        );
        let mut log = RequestLog::open(&home.kept()).unwrap();
        home.update(&mut log);
        let before = home.told(0);
        assert_eq!(before["threads"], serde_json::json!([]));

        // The thread's newest session is "new". The turn from before it ended with the reply "l1".
        home.threads(r#"
            INSERT INTO orchestration_v2_projection_provider_threads VALUES ('p', '{"nativeThreadRef":{"nativeId":"new"}}');
            INSERT INTO orchestration_v2_projection_provider_turns VALUES
              ('t', 'p', '2026-11-28T07:59:00.000Z', '2026-11-28T08:01:00.000Z', '{"nativeTurnRef":{"nativeId":"l1"}}');"#);
        home.update(&mut log);
        let told = home.told(before["last"].as_i64().unwrap());
        assert_eq!(told["threads"], serde_json::json!(["t"]));
        let mut seen: Vec<_> = told["requests"]
            .as_array()
            .unwrap()
            .iter()
            .map(|request| (request[6].as_i64().unwrap(), request[4].as_i64().unwrap()))
            .collect();
        seen.sort_unstable();
        assert_eq!(seen, [(5, 0), (6, 1), (7, 0)]);
    }

    #[test]
    fn codex_counts_a_request_when_its_total_moves_and_a_helper_belongs_to_its_parent() {
        let home = Home::new("codex");
        home.add(
            ".codex/sessions/2026/11/28/one.jsonl",
            &[
                codex("session_meta", r#"{"id":"c1","session_id":"c1"}"#),
                codex("turn_context", r#"{"model":"gpt-6.1-sol"}"#),
                codex("event_msg", r#"{"type":"token_count","info":null}"#),
                count(1010, 1000, 900, 10),
                count(1010, 1000, 900, 10),
                count(3030, 2000, 1500, 20),
            ]
            .concat(),
        );
        home.add(
            ".codex/sessions/2026/11/28/two.jsonl",
            &[
                codex("session_meta", r#"{"id":"c2","parent_thread_id":"c1"}"#),
                codex("session_meta", r#"{"id":"c1","session_id":"c1"}"#),
                codex("turn_context", r#"{"model":"gpt-6-luna"}"#),
                count(55, 50, 0, 5),
            ]
            .concat(),
        );
        home.threads(r#"
            INSERT INTO orchestration_v2_projection_provider_threads VALUES ('p', '{"nativeThreadRef":{"nativeId":"c1"}}');
            INSERT INTO orchestration_v2_projection_provider_turns VALUES ('t', 'p', '2026-11-28T07:59:00.000Z', NULL, '{}');"#);
        let mut log = RequestLog::open(&home.kept()).unwrap();
        home.update(&mut log);
        let told = home.told(0);
        let mut seen: Vec<_> = told["requests"]
            .as_array()
            .unwrap()
            .iter()
            .map(|one| {
                (
                    one[3].as_i64(),
                    one[4].as_i64().unwrap(),
                    one[5].as_i64().unwrap(),
                    one[6].as_i64().unwrap(),
                    one[7].as_i64().unwrap(),
                )
            })
            .collect();
        seen.sort_unstable();
        assert_eq!(
            seen,
            [
                (Some(0), 0, 100, 10, 900),
                (Some(0), 0, 500, 20, 1500),
                (Some(0), 1, 50, 5, 0)
            ]
        );
    }

    #[test]
    fn a_copied_session_makes_no_request_of_its_own() {
        let home = Home::new("copy");
        home.add(
            ".claude/projects/a/first.jsonl",
            &claude("m1", "l1", "first", 5, ""),
        );
        // The name of the copy comes before, and it was written to last.
        std::thread::sleep(Duration::from_millis(20));
        home.add(
            ".claude/projects/a/copy.jsonl",
            &(claude("m1", "l1", "copy", 9, "") + &claude("m2", "l2", "copy", 7, "")),
        );
        let mut log = RequestLog::open(&home.kept()).unwrap();
        home.update(&mut log);
        let mut kept = log
            .db
            .prepare("SELECT session, output FROM request ORDER BY id")
            .unwrap();
        let kept: Vec<(String, i64)> = kept
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
            .unwrap()
            .collect::<rusqlite::Result<_>>()
            .unwrap();
        assert_eq!(kept, [("first".to_string(), 9), ("copy".to_string(), 7)]);
    }

    #[test]
    fn what_is_too_old_is_not_kept() {
        let home = Home::new("old");
        home.add(
            ".claude/projects/a/s1.jsonl",
            &claude("m1", "l1", "s1", 5, ""),
        );
        let mut log = RequestLog::open(&home.kept()).unwrap();
        home.update(&mut log);
        log.update(&Places::of(&home.0), NOW + KEPT_SECONDS)
            .unwrap();
        assert!(home.told(0)["requests"].as_array().unwrap().is_empty());
    }

    #[test]
    fn a_machine_without_requests_and_a_wrong_question_are_told_apart() {
        let home = Home::new("wrong");
        assert_eq!(answer(None, "since=0").status, 404);
        assert_eq!(answer(Some(&home.kept()), "since=0").status, 404);
        RequestLog::open(&home.kept()).unwrap();
        assert_eq!(answer(Some(&home.kept()), "after=3").status, 400);
        let answered = answer(Some(&home.kept()), "since=0&after=3");
        let body: serde_json::Value = serde_json::from_str(&answered.body).unwrap();
        assert_eq!(
            (answered.status, body["complete"].as_bool()),
            (200, Some(false))
        );
    }
}
