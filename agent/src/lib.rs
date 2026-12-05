use serde::{Deserialize, Serialize};
use std::collections::{HashMap, VecDeque};
use std::fs::{self, OpenOptions};
use std::io::{BufRead, BufReader, Write};
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

/// Current unix timestamp in seconds (fractional).
pub fn now_unix() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct HealthResponse {
    pub status: String,
    pub hostname: String,
    pub version: String,
    pub uptime_seconds: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ProcessMetric {
    pub pid: u32,
    pub name: String,
    pub cpu_percent: f32,
    pub memory_bytes: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub project: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub t3_thread_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ThreadResourceUsage {
    pub project: String,
    pub thread_id: String,
    pub cpu_percent: f32,
    pub memory_bytes: u64,
    pub process_count: usize,
    pub top_process: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct MachineSnapshot {
    pub hostname: String,
    pub os: String,
    pub arch: String,
    pub observed_at: f64,
    pub uptime_seconds: u64,
    pub cpu_percent: f32,
    pub cpu_cores: usize,
    pub load_1m: f64,
    pub load_5m: f64,
    pub load_15m: f64,
    pub memory_used_bytes: u64,
    pub memory_total_bytes: u64,
    pub swap_used_bytes: u64,
    pub swap_total_bytes: u64,
    pub top_cpu_processes: Vec<ProcessMetric>,
    pub top_memory_processes: Vec<ProcessMetric>,
    pub t3_threads: Vec<ThreadResourceUsage>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct MachineSample {
    pub observed_at: f64,
    pub cpu_percent: f32,
    pub memory_used_bytes: u64,
    pub memory_total_bytes: u64,
    pub load_1m: f64,
}

impl From<&MachineSnapshot> for MachineSample {
    fn from(s: &MachineSnapshot) -> Self {
        Self {
            observed_at: s.observed_at,
            cpu_percent: s.cpu_percent,
            memory_used_bytes: s.memory_used_bytes,
            memory_total_bytes: s.memory_total_bytes,
            load_1m: s.load_1m,
        }
    }
}

/// Extracts `(project, thread_worktree_id)` from a process's working directory or command line
/// when it runs inside a T3 Code worktree (`.../.t3/worktrees/<project>/<thread-id>...`).
pub fn correlate_t3_worktree(text: &str) -> Option<(String, String)> {
    let normalized = text.replace('\\', "/");
    let marker = "/.t3/worktrees/";
    let idx = normalized.find(marker)?;
    let rest = &normalized[idx + marker.len()..];
    let mut parts = rest.split('/').filter(|p| !p.is_empty());
    let project = parts.next()?.trim();
    let thread_raw = parts.next()?.trim();
    // Strip trailing punctuation if extracted from a command-line argument.
    let thread = thread_raw.trim_end_matches(|c: char| !c.is_alphanumeric() && c != '-' && c != '_');
    if project.is_empty() || thread.is_empty() {
        return None;
    }
    Some((project.to_string(), thread.to_string()))
}

/// Aggregates per-process metrics by T3 Code `(project, thread_id)`, sorted by highest CPU then memory.
pub fn aggregate_t3_threads(processes: &[ProcessMetric]) -> Vec<ThreadResourceUsage> {
    struct Acc {
        cpu: f32,
        mem: u64,
        count: usize,
        top_score: f64,
        top_name: String,
    }

    let mut groups: HashMap<(String, String), Acc> = HashMap::new();
    for proc in processes {
        if let (Some(project), Some(thread_id)) = (&proc.project, &proc.t3_thread_id) {
            let key = (project.clone(), thread_id.clone());
            let score = (proc.cpu_percent as f64) * 100.0 + (proc.memory_bytes as f64) / 10_000_000.0;
            let entry = groups.entry(key).or_insert_with(|| Acc {
                cpu: 0.0,
                mem: 0,
                count: 0,
                top_score: -1.0,
                top_name: proc.name.clone(),
            });
            entry.cpu += proc.cpu_percent;
            entry.mem = entry.mem.saturating_add(proc.memory_bytes);
            entry.count += 1;
            if score > entry.top_score {
                entry.top_score = score;
                entry.top_name = proc.name.clone();
            }
        }
    }

    let mut list: Vec<ThreadResourceUsage> = groups
        .into_iter()
        .map(|((project, thread_id), acc)| ThreadResourceUsage {
            project,
            thread_id,
            cpu_percent: acc.cpu,
            memory_bytes: acc.mem,
            process_count: acc.count,
            top_process: acc.top_name,
        })
        .collect();
    list.sort_by(|a, b| {
        b.cpu_percent
            .partial_cmp(&a.cpu_percent)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then_with(|| b.memory_bytes.cmp(&a.memory_bytes))
    });
    list
}

/// Rolling in-memory + optional JSONL history buffer.
pub struct HistoryRing {
    samples: VecDeque<MachineSample>,
    max_age_seconds: f64,
    last_persisted_at: f64,
    persist_interval_seconds: f64,
}

impl HistoryRing {
    pub fn new(max_age_seconds: f64, persist_interval_seconds: f64) -> Self {
        Self {
            samples: VecDeque::new(),
            max_age_seconds,
            last_persisted_at: 0.0,
            persist_interval_seconds,
        }
    }

    pub fn load_from_file(path: &Path, max_age_seconds: f64, persist_interval_seconds: f64) -> Self {
        let mut ring = Self::new(max_age_seconds, persist_interval_seconds);
        let Ok(file) = fs::File::open(path) else {
            return ring;
        };
        let cutoff = now_unix() - max_age_seconds;
        for line in BufReader::new(file).lines().map_while(Result::ok) {
            if let Ok(sample) = serde_json::from_str::<MachineSample>(&line) {
                if sample.observed_at >= cutoff {
                    ring.last_persisted_at = ring.last_persisted_at.max(sample.observed_at);
                    ring.samples.push_back(sample);
                }
            }
        }
        ring
    }

    pub fn push(&mut self, sample: MachineSample, history_file: Option<&Path>) {
        let cutoff = sample.observed_at - self.max_age_seconds;
        while self
            .samples
            .front()
            .is_some_and(|oldest| oldest.observed_at < cutoff)
        {
            self.samples.pop_front();
        }
        let should_persist = sample.observed_at - self.last_persisted_at >= self.persist_interval_seconds;
        self.samples.push_back(sample.clone());

        if should_persist {
            if let Some(path) = history_file {
                if let Some(parent) = path.parent() {
                    let _ = fs::create_dir_all(parent);
                }
                if let Ok(mut file) = OpenOptions::new().create(true).append(true).open(path) {
                    if let Ok(line) = serde_json::to_string(&sample) {
                        let _ = writeln!(file, "{line}");
                        self.last_persisted_at = sample.observed_at;
                    }
                }
            }
        }
    }

    pub fn query(&self, window_seconds: f64, max_points: usize) -> Vec<MachineSample> {
        let latest = self.samples.back().map(|s| s.observed_at).unwrap_or_else(now_unix);
        let cutoff = latest - window_seconds;
        let filtered: Vec<MachineSample> = self
            .samples
            .iter()
            .filter(|s| s.observed_at >= cutoff)
            .cloned()
            .collect();
        if max_points == 0 || filtered.len() <= max_points {
            return filtered;
        }
        let step = (filtered.len() as f64) / (max_points as f64);
        (0..max_points)
            .map(|i| {
                let idx = ((i as f64) * step).floor() as usize;
                filtered[idx.min(filtered.len() - 1)].clone()
            })
            .collect()
    }
}

/// Constant-time string comparison for bearer token verification.
pub fn constant_time_eq(a: &str, b: &str) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (x, y) in a.bytes().zip(b.bytes()) {
        diff |= x ^ y;
    }
    diff == 0
}

#[derive(Debug, PartialEq)]
pub struct HttpResponse {
    pub status: u16,
    pub reason: &'static str,
    pub body: String,
}

impl HttpResponse {
    pub fn ok_json<T: Serialize>(value: &T) -> Self {
        Self {
            status: 200,
            reason: "OK",
            body: serde_json::to_string(value).unwrap_or_else(|_| "{}".to_string()),
        }
    }

    pub fn error(status: u16, reason: &'static str, message: &str) -> Self {
        Self {
            status,
            reason,
            body: serde_json::json!({ "error": message }).to_string(),
        }
    }

    pub fn to_wire(&self) -> String {
        format!(
            "HTTP/1.1 {} {}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
            self.status,
            self.reason,
            self.body.len(),
            self.body
        )
    }
}

/// Pure HTTP router for `GET /v1/health`, `GET /v1/snapshot`, and `GET /v1/history`.
pub fn route_request(
    method: &str,
    target: &str,
    auth_header: Option<&str>,
    expected_token: Option<&str>,
    snapshot: &MachineSnapshot,
    history: &HistoryRing,
) -> HttpResponse {
    if method != "GET" {
        return HttpResponse::error(405, "Method Not Allowed", "Only GET is supported");
    }

    let (path, query) = match target.split_once('?') {
        Some((p, q)) => (p, Some(q)),
        None => (target, None),
    };

    if path == "/v1/health" {
        return HttpResponse::ok_json(&HealthResponse {
            status: "ok".to_string(),
            hostname: snapshot.hostname.clone(),
            version: env!("CARGO_PKG_VERSION").to_string(),
            uptime_seconds: snapshot.uptime_seconds,
        });
    }

    if let Some(expected) = expected_token.filter(|t| !t.is_empty()) {
        let provided = auth_header
            .and_then(|h| h.strip_prefix("Bearer ").or_else(|| h.strip_prefix("bearer ")))
            .unwrap_or("");
        if !constant_time_eq(provided.trim(), expected) {
            return HttpResponse::error(401, "Unauthorized", "Missing or invalid bearer token");
        }
    }

    match path {
        "/v1/snapshot" => HttpResponse::ok_json(snapshot),
        "/v1/history" => {
            let mut window_seconds = 3600.0;
            let mut max_points = 360usize;
            if let Some(q) = query {
                for pair in q.split('&') {
                    if let Some((k, v)) = pair.split_once('=') {
                        match k {
                            "minutes" => {
                                if let Ok(m) = v.parse::<f64>() {
                                    window_seconds = (m.max(1.0)) * 60.0;
                                }
                            }
                            "hours" => {
                                if let Ok(h) = v.parse::<f64>() {
                                    window_seconds = (h.max(0.1)) * 3600.0;
                                }
                            }
                            "max_points" => {
                                if let Ok(p) = v.parse::<usize>() {
                                    max_points = p.clamp(10, 2000);
                                }
                            }
                            _ => {}
                        }
                    }
                }
            }
            let samples = history.query(window_seconds, max_points);
            HttpResponse::ok_json(&serde_json::json!({
                "hostname": snapshot.hostname,
                "samples": samples
            }))
        }
        _ => HttpResponse::error(404, "Not Found", "Unknown endpoint"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_snapshot() -> MachineSnapshot {
        MachineSnapshot {
            hostname: "mac-studio".to_string(),
            os: "macos".to_string(),
            arch: "aarch64".to_string(),
            observed_at: 1_700_000_000.0,
            uptime_seconds: 86_400,
            cpu_percent: 34.5,
            cpu_cores: 16,
            load_1m: 3.2,
            load_5m: 2.8,
            load_15m: 2.1,
            memory_used_bytes: 32_000_000_000,
            memory_total_bytes: 68_719_476_736,
            swap_used_bytes: 0,
            swap_total_bytes: 0,
            top_cpu_processes: vec![],
            top_memory_processes: vec![],
            t3_threads: vec![],
        }
    }

    #[test]
    fn correlates_t3_worktree_paths() {
        let cwd = "/Users/thijs/.t3/worktrees/hubbar/t3-0f15ee4e-359d7f44ab90b58c/Sources";
        assert_eq!(
            correlate_t3_worktree(cwd),
            Some(("hubbar".to_string(), "t3-0f15ee4e-359d7f44ab90b58c".to_string()))
        );
        assert_eq!(correlate_t3_worktree("/Users/thijs/code/normal"), None);
    }

    #[test]
    fn aggregates_t3_thread_resources() {
        let procs = vec![
            ProcessMetric {
                pid: 1,
                name: "swiftc".into(),
                cpu_percent: 45.0,
                memory_bytes: 2_000_000_000,
                project: Some("hubbar".into()),
                t3_thread_id: Some("t3-aaa".into()),
            },
            ProcessMetric {
                pid: 2,
                name: "ld".into(),
                cpu_percent: 15.0,
                memory_bytes: 500_000_000,
                project: Some("hubbar".into()),
                t3_thread_id: Some("t3-aaa".into()),
            },
            ProcessMetric {
                pid: 3,
                name: "node".into(),
                cpu_percent: 12.0,
                memory_bytes: 800_000_000,
                project: Some("web".into()),
                t3_thread_id: Some("t3-bbb".into()),
            },
        ];
        let threads = aggregate_t3_threads(&procs);
        assert_eq!(threads.len(), 2);
        assert_eq!(threads[0].project, "hubbar");
        assert_eq!(threads[0].cpu_percent, 60.0);
        assert_eq!(threads[0].memory_bytes, 2_500_000_000);
        assert_eq!(threads[0].process_count, 2);
        assert_eq!(threads[0].top_process, "swiftc");
    }

    #[test]
    fn routes_requests_with_bearer_auth_and_history_query() {
        let snap = sample_snapshot();
        let mut ring = HistoryRing::new(86_400.0, 60.0);
        for i in 0..10 {
            ring.push(
                MachineSample {
                    observed_at: 1_700_000_000.0 + (i as f64) * 60.0,
                    cpu_percent: 20.0 + i as f32,
                    memory_used_bytes: 32_000_000_000,
                    memory_total_bytes: 68_719_476_736,
                    load_1m: 2.0,
                },
                None,
            );
        }

        // Health is always readable
        let health = route_request("GET", "/v1/health", None, Some("secret"), &snap, &ring);
        assert_eq!(health.status, 200);

        // Snapshot requires matching bearer token
        let unauth = route_request("GET", "/v1/snapshot", None, Some("secret"), &snap, &ring);
        assert_eq!(unauth.status, 401);

        let ok = route_request(
            "GET",
            "/v1/snapshot",
            Some("Bearer secret"),
            Some("secret"),
            &snap,
            &ring,
        );
        assert_eq!(ok.status, 200);

        // History returns bounded window
        let hist = route_request(
            "GET",
            "/v1/history?minutes=5",
            Some("Bearer secret"),
            Some("secret"),
            &snap,
            &ring,
        );
        assert_eq!(hist.status, 200);
        assert!(hist.body.contains("mac-studio"));
    }
}
