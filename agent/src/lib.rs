pub mod gpu;
pub mod requests;
pub mod runs;

use serde::{Deserialize, Serialize};
use std::collections::{HashMap, VecDeque};
use std::fs::{self, OpenOptions};
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom, Write};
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
    /// The disks a person thinks of, the start disk first. Older agents send none.
    #[serde(default)]
    pub disks: Vec<DiskUsage>,
    /// How fast the machine sends and receives over its real network interfaces. None from older
    /// agents, and when no time passed between two readings.
    #[serde(default)]
    pub network: Option<NetworkRate>,
    /// The graphics processors whose drivers tell how busy they are. None from older agents.
    #[serde(default)]
    pub gpus: Vec<gpu::GpuUsage>,
}

/// Bytes a second over the machine's real network interfaces, summed.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq)]
pub struct NetworkRate {
    pub received_bytes_per_second: f64,
    pub sent_bytes_per_second: f64,
}

/// What every real interface has received and sent since it came up, at one moment.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct NetworkReading {
    /// Seconds on a clock that only goes forward.
    pub at: f64,
    /// Interface name to its total bytes received and sent.
    pub totals: HashMap<String, (u64, u64)>,
}

/// Interface names that are not a way out of the machine, for systems that do not say: loopback,
/// tunnels, and the bridges and virtual links of containers and virtual machines, whose traffic
/// also crosses a real interface.
const VIRTUAL_INTERFACES: [&str; 17] = [
    "lo",
    "utun",
    "gif",
    "stf",
    "awdl",
    "llw",
    "anpi",
    "ap",
    "bridge",
    "docker",
    "veth",
    "br-",
    "virbr",
    "vmnet",
    "vboxnet",
    "tailscale",
    "wg",
];

/// Whether an interface is a network card of the machine, so its traffic is counted once.
/// sysinfo gives no kind, so the system decides where it can: Linux gives each card a `device`
/// (bridges, bonds, VLANs and virtual links have none), and macOS names its cards `en`. Elsewhere
/// the name decides. An interface without a hardware address (loopback, tunnels) is never one.
pub fn is_real_interface(
    os: &str,
    name: &str,
    has_hardware_address: bool,
    has_device: bool,
) -> bool {
    has_hardware_address
        && match os {
            "linux" => has_device,
            "macos" => name.starts_with("en"),
            _ => !VIRTUAL_INTERFACES
                .iter()
                .any(|prefix| name.starts_with(prefix)),
        }
}

/// The rate between two readings. Only interfaces in both count, and one whose counters went
/// back (it restarted) is left out. None when no time passed.
pub fn network_rate(before: &NetworkReading, now: &NetworkReading) -> Option<NetworkRate> {
    let seconds = now.at - before.at;
    if seconds <= 0.0 {
        return None;
    }
    let (mut received, mut sent) = (0u64, 0u64);
    for (name, (now_in, now_out)) in &now.totals {
        let Some((before_in, before_out)) = before.totals.get(name) else {
            continue;
        };
        if let (Some(got), Some(gave)) = (
            now_in.checked_sub(*before_in),
            now_out.checked_sub(*before_out),
        ) {
            received += got;
            sent += gave;
        }
    }
    Some(NetworkRate {
        received_bytes_per_second: received as f64 / seconds,
        sent_bytes_per_second: sent as f64 / seconds,
    })
}

/// How full one disk is.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct DiskUsage {
    pub name: String,
    pub mount_point: String,
    pub total_bytes: u64,
    pub available_bytes: u64,
}

/// Mount points that are parts of the system rather than disks a person fills: macOS's hidden
/// APFS volumes, and Linux's boot, snap and kernel file systems.
const SYSTEM_MOUNTS: [&str; 8] = [
    "/System/Volumes/",
    "/private/var/vm",
    "/boot",
    "/snap/",
    "/run",
    "/dev",
    "/sys",
    "/proc",
];

/// The disks worth showing, the start disk first: system mounts, disks under 1 GiB, and second
/// mounts of a disk already listed (same size and same free space) are left out.
pub fn pick_disks(mut disks: Vec<DiskUsage>) -> Vec<DiskUsage> {
    disks.retain(|disk| {
        disk.total_bytes >= 1 << 30
            && !SYSTEM_MOUNTS
                .iter()
                .any(|prefix| disk.mount_point.starts_with(prefix))
    });
    disks.sort_by(|a, b| {
        (a.mount_point != "/")
            .cmp(&(b.mount_point != "/"))
            .then(a.mount_point.len().cmp(&b.mount_point.len()))
            .then(a.mount_point.cmp(&b.mount_point))
    });
    let mut seen: Vec<(u64, u64)> = Vec::new();
    disks.retain(|disk| {
        let key = (disk.total_bytes, disk.available_bytes);
        let fresh = !seen.contains(&key);
        seen.push(key);
        fresh
    });
    disks
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct MachineSample {
    pub observed_at: f64,
    pub cpu_percent: f32,
    pub memory_used_bytes: u64,
    pub memory_total_bytes: u64,
    pub load_1m: f64,
    /// The busiest graphics processor. None when none tells, and from before this was kept.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub gpu_percent: Option<f32>,
}

impl From<&MachineSnapshot> for MachineSample {
    fn from(s: &MachineSnapshot) -> Self {
        Self {
            observed_at: s.observed_at,
            cpu_percent: s.cpu_percent,
            memory_used_bytes: s.memory_used_bytes,
            memory_total_bytes: s.memory_total_bytes,
            load_1m: s.load_1m,
            gpu_percent: gpu::busiest(&s.gpus),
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
    // Stop at the first whitespace or quote in case a full command line was passed.
    let path_token = rest
        .split(|c: char| c.is_whitespace() || c == '\'' || c == '"')
        .next()?;
    let mut parts = path_token.split('/').filter(|p| !p.is_empty());
    let project = parts.next()?.trim();
    let thread_raw = parts.next()?.trim();
    // Strip trailing punctuation if extracted from a command-line argument.
    let thread =
        thread_raw.trim_end_matches(|c: char| !c.is_alphanumeric() && c != '-' && c != '_');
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
            let score =
                (proc.cpu_percent as f64) * 100.0 + (proc.memory_bytes as f64) / 10_000_000.0;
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

/// Rolling history in memory, with a copy on disk of one JSON sample per line.
///
/// New samples are added to the end of the file together, once per `persist_interval_seconds`.
/// Samples that are too old stay in the file until they are a `STALE_SHARE` of it, so the file is
/// rarely written whole and its size stays bound.
pub struct HistoryRing {
    samples: VecDeque<MachineSample>,
    max_age_seconds: f64,
    last_persisted_at: f64,
    persist_interval_seconds: f64,
    /// How many of the newest samples the file does not hold yet.
    unsaved: usize,
    /// How many lines of the file are no longer in memory.
    stale_lines: usize,
}

/// The file is written anew once it holds one stale line for so many that still count.
const STALE_SHARE: usize = 4;

/// Work returned by `HistoryRing::push_memory` to execute disk I/O outside any lock.
#[derive(Debug, PartialEq)]
pub enum PersistAction {
    None,
    /// Adds samples to the end of the file.
    Append(Vec<MachineSample>),
    /// Replaces the file by these samples.
    Compact(Vec<MachineSample>),
}

impl HistoryRing {
    pub fn new(max_age_seconds: f64, persist_interval_seconds: f64) -> Self {
        Self {
            samples: VecDeque::new(),
            max_age_seconds,
            last_persisted_at: 0.0,
            persist_interval_seconds,
            unsaved: 0,
            stale_lines: 0,
        }
    }

    /// Takes over what a file holds. A line that can't be read, such as one cut off by a crash, is
    /// passed over and costs no other.
    pub fn load_from_file(
        path: &Path,
        max_age_seconds: f64,
        persist_interval_seconds: f64,
    ) -> Self {
        let mut ring = Self::new(max_age_seconds, persist_interval_seconds);
        let Ok(file) = fs::File::open(path) else {
            return ring;
        };
        let cutoff = now_unix() - max_age_seconds;
        for line in BufReader::new(file).split(b'\n').map_while(Result::ok) {
            match serde_json::from_slice::<MachineSample>(&line) {
                Ok(sample) if sample.observed_at >= cutoff => {
                    ring.last_persisted_at = ring.last_persisted_at.max(sample.observed_at);
                    ring.samples.push_back(sample);
                }
                _ => ring.stale_lines += 1,
            }
        }
        ring
    }

    /// Updates the in-memory ring and returns the persistence work to perform outside any lock.
    /// Tell `mark_persisted` when that succeeded; otherwise the next one holds the same samples too.
    pub fn push_memory(&mut self, sample: MachineSample, has_history_file: bool) -> PersistAction {
        let cutoff = sample.observed_at - self.max_age_seconds;
        while self
            .samples
            .front()
            .is_some_and(|oldest| oldest.observed_at < cutoff)
        {
            self.samples.pop_front();
            // One that never reached the file leaves no line there.
            if self.unsaved > self.samples.len() {
                self.unsaved = self.samples.len();
            } else {
                self.stale_lines += 1;
            }
        }
        let should_persist = has_history_file
            && sample.observed_at - self.last_persisted_at >= self.persist_interval_seconds;
        self.samples.push_back(sample);
        self.unsaved += 1;

        if !should_persist {
            PersistAction::None
        } else if self.stale_lines * STALE_SHARE >= self.samples.len() {
            PersistAction::Compact(self.samples.iter().cloned().collect())
        } else {
            let saved = self.samples.len() - self.unsaved;
            PersistAction::Append(self.samples.range(saved..).cloned().collect())
        }
    }

    /// Records that `action`, the last one given, succeeded on disk.
    pub fn mark_persisted(&mut self, action: &PersistAction) {
        let (PersistAction::Append(samples) | PersistAction::Compact(samples)) = action else {
            return;
        };
        if let Some(newest) = samples.last() {
            self.last_persisted_at = self.last_persisted_at.max(newest.observed_at);
        }
        self.unsaved = 0;
        if matches!(action, PersistAction::Compact(_)) {
            self.stale_lines = 0;
        }
    }

    /// Convenience helper for synchronous callers and tests.
    pub fn push(&mut self, sample: MachineSample, history_file: Option<&Path>) {
        let action = self.push_memory(sample, history_file.is_some());
        if let Some(path) = history_file {
            match execute_persist_action(&action, path) {
                Ok(()) => self.mark_persisted(&action),
                Err(e) => eprintln!("hubbar-node: failed to persist history: {e}"),
            }
        }
    }

    pub fn query(&self, window_seconds: f64, max_points: usize) -> Vec<MachineSample> {
        let latest = self
            .samples
            .back()
            .map(|s| s.observed_at)
            .unwrap_or_else(now_unix);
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

/// Executes a `PersistAction` on disk. The file holds its history at every moment: lines are only
/// added to it, and a new file takes its place only once it is whole.
pub fn execute_persist_action(action: &PersistAction, path: &Path) -> std::io::Result<()> {
    let (PersistAction::Append(samples) | PersistAction::Compact(samples)) = action else {
        return Ok(());
    };
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let mut lines = Vec::new();
    for sample in samples {
        serde_json::to_writer(&mut lines, sample)?;
        lines.push(b'\n');
    }
    if matches!(action, PersistAction::Append(_)) {
        let mut file = OpenOptions::new()
            .create(true)
            .read(true)
            .append(true)
            .open(path)?;
        if !ends_a_line(&mut file)? {
            lines.insert(0, b'\n');
        }
        return file.write_all(&lines);
    }
    let tmp = path.with_extension("jsonl.tmp");
    let mut file = fs::File::create(&tmp)?;
    file.write_all(&lines)?;
    file.sync_all()?;
    fs::rename(&tmp, path)
}

/// Whether what is added next starts a line of its own. A write that was cut off leaves half a line.
fn ends_a_line(file: &mut fs::File) -> std::io::Result<bool> {
    if file.seek(SeekFrom::End(0))? == 0 {
        return Ok(true);
    }
    file.seek(SeekFrom::End(-1))?;
    let mut last = [0];
    file.read_exact(&mut last)?;
    Ok(last == *b"\n")
}

pub const MAX_HTTP_HEADER_BYTES: usize = 16 * 1024;
pub const MAX_HTTP_HEADERS: usize = 64;

#[derive(Debug, PartialEq)]
pub struct ParsedRequestHead {
    pub method: String,
    pub target: String,
    pub auth_header: Option<String>,
}

/// Reads and parses an HTTP/1.x request head with strict byte and header count bounds.
pub fn read_http_head<R: std::io::Read>(reader: R) -> Result<ParsedRequestHead, HttpResponse> {
    use std::io::Read;
    let mut buf = Vec::with_capacity(1024);
    let mut limited = reader.take((MAX_HTTP_HEADER_BYTES + 1) as u64);
    let mut chunk = [0u8; 512];
    loop {
        match limited.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => {
                buf.extend_from_slice(&chunk[..n]);
                if buf.len() > MAX_HTTP_HEADER_BYTES {
                    return Err(HttpResponse::error(
                        431,
                        "Request Header Fields Too Large",
                        "Request headers exceed 16 KB limit",
                    ));
                }
                if buf.windows(4).any(|w| w == b"\r\n\r\n") || buf.windows(2).any(|w| w == b"\n\n")
                {
                    break;
                }
            }
            Err(_) => {
                return Err(HttpResponse::error(
                    400,
                    "Bad Request",
                    "Failed to read request",
                ));
            }
        }
    }

    let head = std::str::from_utf8(&buf).map_err(|_| {
        HttpResponse::error(400, "Bad Request", "Invalid UTF-8 in HTTP request head")
    })?;
    let mut lines = head.lines();
    let request_line = lines.next().unwrap_or("").trim();
    if request_line.is_empty() {
        return Err(HttpResponse::error(
            400,
            "Bad Request",
            "Empty request line",
        ));
    }
    let mut parts = request_line.split_whitespace();
    let method = parts.next().unwrap_or("").to_string();
    let target = parts.next().unwrap_or("/").to_string();

    let mut auth_header: Option<String> = None;
    let mut header_count = 0usize;
    for line in lines {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            break;
        }
        header_count += 1;
        if header_count > MAX_HTTP_HEADERS {
            return Err(HttpResponse::error(
                431,
                "Request Header Fields Too Large",
                "Too many HTTP headers",
            ));
        }
        if let Some((k, v)) = trimmed.split_once(':') {
            if k.eq_ignore_ascii_case("authorization") {
                auth_header = Some(v.trim().to_string());
            }
        }
    }

    Ok(ParsedRequestHead {
        method,
        target,
        auth_header,
    })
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

/// The answer to who does not bring the token this machine asks for.
pub fn refusal(auth_header: Option<&str>, expected_token: Option<&str>) -> Option<HttpResponse> {
    let expected = expected_token.filter(|t| !t.is_empty())?;
    let provided = auth_header
        .and_then(|h| {
            h.strip_prefix("Bearer ")
                .or_else(|| h.strip_prefix("bearer "))
        })
        .unwrap_or("");
    (!constant_time_eq(provided.trim(), expected))
        .then(|| HttpResponse::error(401, "Unauthorized", "Missing or invalid bearer token"))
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

    if let Some(refused) = refusal(auth_header, expected_token) {
        return refused;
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
            disks: vec![],
            network: None,
            gpus: vec![],
        }
    }

    fn disk(mount: &str, total_gib: u64, free_gib: u64) -> DiskUsage {
        DiskUsage {
            name: mount.to_string(),
            mount_point: mount.to_string(),
            total_bytes: total_gib << 30,
            available_bytes: free_gib << 30,
        }
    }

    #[test]
    fn picks_the_disks_a_person_fills() {
        let picked = pick_disks(vec![
            disk("/Volumes/Backup", 2000, 900),
            disk("/System/Volumes/Data", 1000, 400),
            disk("/System/Volumes/VM", 1000, 400),
            disk("/", 1000, 400),
            disk("/home", 1000, 400),
            disk("/boot/efi", 1, 0),
            disk("/mnt/tiny", 0, 0),
            disk("/data", 500, 100),
        ]);
        let mounts: Vec<&str> = picked.iter().map(|d| d.mount_point.as_str()).collect();
        assert_eq!(mounts, vec!["/", "/data", "/Volumes/Backup"]);
    }

    #[test]
    fn reads_a_snapshot_without_disks() {
        let mut json = serde_json::to_value(sample_snapshot()).unwrap();
        json.as_object_mut().unwrap().remove("disks");
        let read: MachineSnapshot = serde_json::from_value(json).unwrap();
        assert!(read.disks.is_empty());
        let mut with = sample_snapshot();
        with.disks = vec![disk("/", 1000, 400)];
        let text = serde_json::to_string(&with).unwrap();
        assert!(text.contains(r#""mount_point":"/""#));
        assert_eq!(
            serde_json::from_str::<MachineSnapshot>(&text).unwrap(),
            with
        );
    }

    #[test]
    fn picks_the_interfaces_that_leave_the_machine() {
        // Linux: a card has a device; a bridge, bond, VLAN or virtual link has none.
        assert!(is_real_interface("linux", "enp3s0", true, true));
        assert!(is_real_interface("linux", "wlan0", true, true));
        for name in ["br0", "bond0", "eth0.100", "vnet3", "docker0", "lo"] {
            assert!(!is_real_interface("linux", name, true, false), "{name}");
        }
        assert!(!is_real_interface("linux", "eth0", false, true));
        // macOS: cards are named en.
        assert!(is_real_interface("macos", "en0", true, false));
        for name in [
            "bridge0", "vmenet0", "awdl0", "llw0", "anpi0", "ap1", "nan0",
        ] {
            assert!(!is_real_interface("macos", name, true, false), "{name}");
        }
        assert!(!is_real_interface("macos", "en5", false, false));
        // Elsewhere the name decides.
        assert!(is_real_interface("windows", "Ethernet", true, false));
        for name in [
            "lo0", "utun3", "docker0", "veth12ab", "br-4f2e", "virbr0", "wg0",
        ] {
            assert!(!is_real_interface("windows", name, true, false), "{name}");
        }
        assert!(!is_real_interface("windows", "Ethernet", false, false));
    }

    fn reading(at: f64, totals: &[(&str, u64, u64)]) -> NetworkReading {
        NetworkReading {
            at,
            totals: totals
                .iter()
                .map(|(name, got, gave)| (name.to_string(), (*got, *gave)))
                .collect(),
        }
    }

    #[test]
    fn works_out_the_rate_between_two_readings() {
        let before = reading(100.0, &[("en0", 1_000, 500), ("en1", 0, 0)]);
        let now = reading(105.0, &[("en0", 11_000, 1_500), ("en1", 5_000, 0)]);
        let rate = network_rate(&before, &now).unwrap();
        assert_eq!(rate.received_bytes_per_second, 3_000.0);
        assert_eq!(rate.sent_bytes_per_second, 200.0);

        // An interface that came up or restarted in between says nothing about the rate.
        let now = reading(
            102.0,
            &[("en0", 3_000, 900), ("en1", 10, 0), ("en7", 9_999, 9_999)],
        );
        let before = reading(100.0, &[("en0", 1_000, 500), ("en1", 500, 0)]);
        let rate = network_rate(&before, &now).unwrap();
        assert_eq!(rate.received_bytes_per_second, 1_000.0);
        assert_eq!(rate.sent_bytes_per_second, 200.0);

        assert_eq!(network_rate(&now, &now), None);
        assert_eq!(network_rate(&now, &before), None);
    }

    #[test]
    fn reads_a_snapshot_and_a_history_without_gpus() {
        let mut json = serde_json::to_value(sample_snapshot()).unwrap();
        json.as_object_mut().unwrap().remove("gpus");
        let read: MachineSnapshot = serde_json::from_value(json).unwrap();
        assert_eq!(MachineSample::from(&read).gpu_percent, None);
        let old = r#"{"observed_at":1.0,"cpu_percent":10.0,"memory_used_bytes":1,"memory_total_bytes":2,"load_1m":1.0}"#;
        assert_eq!(
            serde_json::from_str::<MachineSample>(old).unwrap(),
            sample(1.0)
        );
    }

    #[test]
    fn reads_a_snapshot_without_network() {
        let mut json = serde_json::to_value(sample_snapshot()).unwrap();
        json.as_object_mut().unwrap().remove("network");
        let read: MachineSnapshot = serde_json::from_value(json).unwrap();
        assert_eq!(read.network, None);
        let mut with = sample_snapshot();
        with.network = Some(NetworkRate {
            received_bytes_per_second: 1_250_000.0,
            sent_bytes_per_second: 80_000.0,
        });
        let text = serde_json::to_string(&with).unwrap();
        assert!(text.contains(r#""received_bytes_per_second":1250000.0"#));
        assert_eq!(
            serde_json::from_str::<MachineSnapshot>(&text).unwrap(),
            with
        );
    }

    #[test]
    fn correlates_t3_worktree_paths() {
        let cwd = "/Users/developer/.t3/worktrees/hubbar/t3-sample-thread/Sources";
        assert_eq!(
            correlate_t3_worktree(cwd),
            Some(("hubbar".to_string(), "t3-sample-thread".to_string()))
        );
        assert_eq!(correlate_t3_worktree("/Users/developer/code/normal"), None);

        let cmd = "node /Users/developer/.t3/worktrees/hubbar/t3-abc --watch src/index.ts";
        assert_eq!(
            correlate_t3_worktree(cmd),
            Some(("hubbar".to_string(), "t3-abc".to_string()))
        );
    }

    #[test]
    fn rejects_oversized_http_headers() {
        let huge = format!(
            "GET /v1/health HTTP/1.1\r\nX-Pad: {}\r\n\r\n",
            "a".repeat(20_000)
        );
        let err = read_http_head(huge.as_bytes()).unwrap_err();
        assert_eq!(err.status, 431);

        let ok = b"GET /v1/snapshot HTTP/1.1\r\nAuthorization: Bearer topsecret\r\n\r\n";
        let parsed = read_http_head(&ok[..]).unwrap();
        assert_eq!(parsed.method, "GET");
        assert_eq!(parsed.target, "/v1/snapshot");
        assert_eq!(parsed.auth_header.as_deref(), Some("Bearer topsecret"));
    }

    fn sample(observed_at: f64) -> MachineSample {
        MachineSample {
            observed_at,
            cpu_percent: 10.0,
            memory_used_bytes: 1,
            memory_total_bytes: 2,
            load_1m: 1.0,
            gpu_percent: None,
        }
    }

    /// A history file of its own in a folder that goes away with it.
    struct TestFile(std::path::PathBuf);

    impl TestFile {
        fn new(name: &str) -> Self {
            let folder = format!("hubbar-node-{name}-{}", std::process::id());
            let file = Self(std::env::temp_dir().join(folder).join("history.jsonl"));
            let _ = fs::remove_dir_all(file.0.parent().unwrap());
            file
        }

        /// The moments of the samples in the file, in its order.
        fn moments(&self) -> Vec<f64> {
            let text = fs::read_to_string(&self.0).unwrap();
            text.lines()
                .map(|line| {
                    serde_json::from_str::<MachineSample>(line)
                        .unwrap()
                        .observed_at
                })
                .collect()
        }
    }

    impl Drop for TestFile {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(self.0.parent().unwrap());
        }
    }

    #[test]
    fn compacts_expired_samples_on_disk() {
        let file = TestFile::new("compacts");
        let mut ring = HistoryRing::new(100.0, 10.0);
        ring.push(sample(1_000.0), Some(&file.0));
        // The first sample is too old now, and as much of the file as what still counts.
        ring.push(sample(1_200.0), Some(&file.0));
        assert_eq!(file.moments(), vec![1_200.0]);
    }

    #[test]
    fn a_full_history_is_rarely_written_whole() {
        let file = TestFile::new("rarely");
        let mut ring = HistoryRing::new(1_000.0, 10.0);
        let (mut appended, mut compacted) = (0, 0);
        for step in 0..3_000 {
            let action = ring.push_memory(sample(f64::from(step) * 5.0), true);
            match &action {
                PersistAction::None => {}
                PersistAction::Append(samples) => appended += samples.len(),
                PersistAction::Compact(samples) => compacted += samples.len(),
            }
            execute_persist_action(&action, &file.0).unwrap();
            ring.mark_persisted(&action);
        }
        assert!(appended > 2_700, "appended {appended}");
        // Each new sample costs the disk a few, and not the whole history of 200.
        assert!(compacted < 3_000 * 5, "compacted {compacted}");

        // The file holds all that memory does, and not much more.
        let (kept, moments) = (ring.query(1_000.0, 0), file.moments());
        let saved = kept.len() - ring.unsaved;
        assert!(moments.len() <= kept.len() * 5 / 4 + 2);
        let kept: Vec<f64> = kept[..saved].iter().map(|s| s.observed_at).collect();
        assert_eq!(moments[moments.len() - saved..], kept);
    }

    #[test]
    fn samples_between_two_writes_reach_the_file() {
        let file = TestFile::new("between");
        let mut ring = HistoryRing::new(1_000.0, 60.0);
        for step in 0..=24 {
            ring.push(sample(1_000.0 + f64::from(step) * 5.0), Some(&file.0));
        }
        let all: Vec<f64> = (0..=24)
            .map(|step| 1_000.0 + f64::from(step) * 5.0)
            .collect();
        assert_eq!(file.moments(), all);
    }

    #[test]
    fn a_failed_write_is_made_up_for() {
        let file = TestFile::new("failed");
        let mut ring = HistoryRing::new(1_000.0, 10.0);
        ring.push(sample(1_000.0), Some(&file.0));
        // The disk was full, so nobody says this one was written.
        ring.push_memory(sample(1_010.0), true);
        ring.push(sample(1_020.0), Some(&file.0));
        assert_eq!(file.moments(), vec![1_000.0, 1_010.0, 1_020.0]);
    }

    #[test]
    fn a_line_cut_off_by_a_crash_costs_no_other() {
        let file = TestFile::new("crash");
        let now = now_unix();
        let mut ring = HistoryRing::new(1_000.0, 10.0);
        ring.push(sample(now - 40.0), Some(&file.0));
        ring.push(sample(now - 30.0), Some(&file.0));
        let mut half = OpenOptions::new().append(true).open(&file.0).unwrap();
        half.write_all(b"{\"observed_at\":17\xff").unwrap();

        let mut ring = HistoryRing::load_from_file(&file.0, 1_000.0, 10.0);
        ring.push_memory(sample(now - 25.0), true);
        ring.push(sample(now - 10.0), Some(&file.0));
        let ring = HistoryRing::load_from_file(&file.0, 1_000.0, 10.0);
        let moments: Vec<f64> = ring.samples.iter().map(|s| s.observed_at).collect();
        assert_eq!(
            moments,
            vec![now - 40.0, now - 30.0, now - 25.0, now - 10.0]
        );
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
                    gpu_percent: None,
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
