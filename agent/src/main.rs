use hubbar_node::{
    aggregate_t3_threads, correlate_t3_worktree, execute_persist_action,
    gpu::read_gpus,
    is_real_interface, network_rate, now_unix, pick_disks, read_http_head, refusal,
    requests::{self, Places, RequestLog},
    route_request, runs, DiskUsage, HistoryRing, HttpResponse, MachineSample, MachineSnapshot,
    NetworkRate, NetworkReading, ProcessMetric,
};
use std::env;
use std::io::Write;
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, RwLock};
use std::thread;
use std::time::{Duration, Instant};
use sysinfo::{Disks, Networks, ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind};

const MAX_CONCURRENT_CONNECTIONS: usize = 32;

struct Config {
    bind: String,
    token: Option<String>,
    allow_unauthenticated: bool,
    interval_secs: u64,
    history_file: Option<PathBuf>,
    hostname_override: Option<String>,
}

impl Config {
    fn from_args() -> Self {
        let mut bind =
            env::var("HUBBAR_NODE_BIND").unwrap_or_else(|_| "127.0.0.1:9410".to_string());
        let mut token = env::var("HUBBAR_NODE_TOKEN").ok().filter(|t| !t.is_empty());
        let mut allow_unauthenticated = env::var("HUBBAR_NODE_ALLOW_UNAUTHENTICATED")
            .ok()
            .is_some_and(|v| v == "1" || v.eq_ignore_ascii_case("true"));
        let mut interval_secs = env::var("HUBBAR_NODE_INTERVAL")
            .ok()
            .and_then(|s| s.parse().ok())
            .unwrap_or(5);
        let mut history_file = match env::var("HUBBAR_NODE_HISTORY") {
            Ok(v) if v.eq_ignore_ascii_case("none") || v.trim().is_empty() => None,
            Ok(v) => Some(PathBuf::from(v)),
            Err(_) => env::var("HOME").ok().map(|h| {
                PathBuf::from(h)
                    .join(".local/share/hubbar-node")
                    .join("history.jsonl")
            }),
        };
        let mut hostname_override = env::var("HUBBAR_NODE_NAME").ok().filter(|s| !s.is_empty());

        let mut args = env::args().skip(1);
        while let Some(arg) = args.next() {
            match arg.as_str() {
                "--bind" => {
                    if let Some(v) = args.next() {
                        bind = v;
                    }
                }
                "--token" => {
                    if let Some(v) = args.next() {
                        token = Some(v);
                    }
                }
                "--allow-unauthenticated" => {
                    allow_unauthenticated = true;
                }
                "--interval" => {
                    if let Some(v) = args.next().and_then(|s| s.parse().ok()) {
                        interval_secs = v;
                    }
                }
                "--history-file" => {
                    if let Some(v) = args.next() {
                        history_file = if v.eq_ignore_ascii_case("none") {
                            None
                        } else {
                            Some(PathBuf::from(v))
                        };
                    }
                }
                "--name" => {
                    if let Some(v) = args.next() {
                        hostname_override = Some(v);
                    }
                }
                "--help" | "-h" => {
                    println!(
                        "hubbar-node {}\n\nUsage: hubbar-node [OPTIONS]\n  --bind <ADDR>             Bind address (default 127.0.0.1:9410)\n  --token <SECRET>          Bearer token (prefer HUBBAR_NODE_TOKEN env var)\n  --allow-unauthenticated   Allow non-loopback bind without a bearer token\n  --interval <SECS>         Sampling interval in seconds (default 5)\n  --history-file <PATH>     JSONL history path, or 'none'\n  --name <HOSTNAME>         Override reported machine hostname",
                        env!("CARGO_PKG_VERSION")
                    );
                    std::process::exit(0);
                }
                _ => {}
            }
        }

        Self {
            bind,
            token,
            allow_unauthenticated,
            interval_secs: interval_secs.max(1),
            history_file,
            hostname_override,
        }
    }
}

fn collect_snapshot(
    sys: &mut System,
    network: &mut NetworkMeter,
    disks: &mut DiskMeter,
    hostname_override: Option<&str>,
) -> MachineSnapshot {
    sys.refresh_cpu_usage();
    sys.refresh_memory();
    // Where a process works tells which agent it belongs to, and is not read unless asked for.
    sys.refresh_processes_specifics(
        ProcessesToUpdate::All,
        true,
        ProcessRefreshKind::nothing()
            // Linux tells every thread of a program as one more program with all of its memory, and
            // there are thousands.
            .without_tasks()
            .with_cpu()
            .with_memory()
            .with_cwd(UpdateKind::OnlyIfNotSet)
            .with_cmd(UpdateKind::OnlyIfNotSet),
    );

    let hostname = hostname_override
        .map(ToString::to_string)
        .or_else(System::host_name)
        .unwrap_or_else(|| "unknown".to_string());
    let load = System::load_average();
    let cores = sys.cpus().len().max(1);

    let mut all_procs: Vec<ProcessMetric> = sys
        .processes()
        .iter()
        // The threads of Linux itself are listed as programs of their own.
        .filter(|(_, process)| process.thread_kind().is_none())
        .map(|(pid, proc)| {
            let cwd_str = proc.cwd().map(|p| p.to_string_lossy().into_owned());
            let correlated = cwd_str
                .as_deref()
                .and_then(correlate_t3_worktree)
                .or_else(|| {
                    proc.cmd()
                        .iter()
                        .find_map(|arg| correlate_t3_worktree(&arg.to_string_lossy()))
                });
            let (project, t3_thread_id) = match correlated {
                Some((p, t)) => (Some(p), Some(t)),
                None => (None, None),
            };
            ProcessMetric {
                pid: pid.as_u32(),
                name: proc.name().to_string_lossy().into_owned(),
                cpu_percent: proc.cpu_usage() / (cores as f32),
                memory_bytes: proc.memory(),
                project,
                t3_thread_id,
            }
        })
        .collect();

    let t3_threads = aggregate_t3_threads(&all_procs);

    all_procs.sort_by(|a, b| {
        b.cpu_percent
            .partial_cmp(&a.cpu_percent)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    let top_cpu_processes = all_procs.iter().take(12).cloned().collect();

    sort_by_memory(&mut all_procs);
    let top_memory_processes = all_procs.iter().take(12).cloned().collect();

    MachineSnapshot {
        hostname,
        os: env::consts::OS.to_string(),
        arch: env::consts::ARCH.to_string(),
        observed_at: now_unix(),
        uptime_seconds: System::uptime(),
        cpu_percent: sys.global_cpu_usage(),
        cpu_cores: cores,
        load_1m: load.one,
        load_5m: load.five,
        load_15m: load.fifteen,
        memory_used_bytes: sys.used_memory(),
        memory_total_bytes: sys.total_memory(),
        swap_used_bytes: sys.used_swap(),
        swap_total_bytes: sys.total_swap(),
        top_cpu_processes,
        top_memory_processes,
        t3_threads,
        disks: disks.read(),
        network: network.rate(),
        gpus: read_gpus(),
    }
}

/// Keeps the last reading of the network counters, so each snapshot can say how fast they moved
/// since the one before.
struct NetworkMeter {
    networks: Networks,
    started: Instant,
    last: Option<NetworkReading>,
}

impl NetworkMeter {
    fn new() -> Self {
        let mut meter = NetworkMeter {
            networks: Networks::new_with_refreshed_list(),
            started: Instant::now(),
            last: None,
        };
        meter.last = Some(meter.read());
        meter
    }

    fn read(&self) -> NetworkReading {
        NetworkReading {
            at: self.started.elapsed().as_secs_f64(),
            totals: self
                .networks
                .list()
                .iter()
                .filter(|(name, data)| {
                    is_real_interface(
                        env::consts::OS,
                        name,
                        !data.mac_address().is_unspecified(),
                        Path::new("/sys/class/net")
                            .join(name)
                            .join("device")
                            .exists(),
                    )
                })
                .map(|(name, data)| {
                    (
                        name.clone(),
                        (data.total_received(), data.total_transmitted()),
                    )
                })
                .collect(),
        }
    }

    fn rate(&mut self) -> Option<NetworkRate> {
        self.networks.refresh(true);
        let now = self.read();
        let rate = self.last.as_ref().and_then(|last| network_rate(last, &now));
        self.last = Some(now);
        rate
    }
}

/// Sorts processes by memory, largest first; processes that use the same memory keep their order.
fn sort_by_memory(processes: &mut [ProcessMetric]) {
    processes.sort_by_key(|p| std::cmp::Reverse(p.memory_bytes));
}

/// Keeps the disks between snapshots: asking macOS how much is free takes more than all the rest
/// of a snapshot, and a disk fills slowly.
#[derive(Default)]
struct DiskMeter {
    last: Option<(Instant, Vec<DiskUsage>)>,
}

impl DiskMeter {
    const INTERVAL: Duration = Duration::from_secs(60);

    fn read(&mut self) -> Vec<DiskUsage> {
        match &self.last {
            Some((at, disks)) if at.elapsed() < Self::INTERVAL => disks.clone(),
            _ => {
                let disks = collect_disks();
                self.last = Some((Instant::now(), disks.clone()));
                disks
            }
        }
    }
}

fn collect_disks() -> Vec<DiskUsage> {
    let disks = Disks::new_with_refreshed_list();
    pick_disks(
        disks
            .list()
            .iter()
            .map(|disk| DiskUsage {
                name: disk.name().to_string_lossy().into_owned(),
                mount_point: disk.mount_point().to_string_lossy().into_owned(),
                total_bytes: disk.total_space(),
                available_bytes: disk.available_space(),
            })
            .collect(),
    )
}

struct SharedState {
    snapshot: MachineSnapshot,
    history: HistoryRing,
}

struct ConnectionGuard(Arc<AtomicUsize>);

impl Drop for ConnectionGuard {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::AcqRel);
    }
}

fn handle_client(
    mut stream: TcpStream,
    state: Arc<RwLock<SharedState>>,
    token: Option<Arc<String>>,
    requests: Option<Arc<PathBuf>>,
    _guard: ConnectionGuard,
) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));

    let token = token.as_deref().map(String::as_str);
    let response = match read_http_head(&stream) {
        // Reads a file, so it stays outside the lock the sampler waits for.
        Ok(head) if head.method == "GET" && head.target.split('?').next() == Some("/v1/runs") => {
            refusal(head.auth_header.as_deref(), token).unwrap_or_else(|| {
                let threads = env::var_os("HOME")
                    .map(|home| Path::new(&home).join(".t3/userdata/statev2.sqlite"));
                let query = head.target.split_once('?').map_or("", |(_, query)| query);
                runs::answer(threads.as_deref(), query)
            })
        }
        Ok(head)
            if head.method == "GET" && head.target.split('?').next() == Some("/v1/requests") =>
        {
            refusal(head.auth_header.as_deref(), token).unwrap_or_else(|| {
                let query = head.target.split_once('?').map_or("", |(_, query)| query);
                requests::answer(requests.as_deref().map(PathBuf::as_path), query)
            })
        }
        Ok(head) => {
            let guard = state.read().unwrap_or_else(|e| e.into_inner());
            route_request(
                &head.method,
                &head.target,
                head.auth_header.as_deref(),
                token,
                &guard.snapshot,
                &guard.history,
            )
        }
        Err(err_response) => err_response,
    };
    let _ = stream.write_all(response.to_wire().as_bytes());
}

/// As often as hubbar asks. Looking at every file takes a fifth of a second.
const REQUESTS_INTERVAL: Duration = Duration::from_secs(60);

/// Keeps what the agents' logs say about their requests up to date, for as long as this runs.
fn keep_requests(file: &Path, places: &Places) {
    let mut log = match RequestLog::open(file) {
        Ok(log) => log,
        Err(error) => {
            eprintln!("hubbar-node: no requests are kept: {error}");
            return;
        }
    };
    let mut said = String::new();
    loop {
        if let Err(error) = log.update(places, now_unix()) {
            // The same trouble comes back every time, and is told once.
            let words = error.to_string();
            if words != said {
                eprintln!("hubbar-node: the agents' requests can't be read: {words}");
                said = words;
            }
        }
        thread::sleep(REQUESTS_INTERVAL);
    }
}

fn main() {
    let config = Config::from_args();
    if let Ok(addr) = config.bind.parse::<SocketAddr>() {
        if !addr.ip().is_loopback() && config.token.is_none() && !config.allow_unauthenticated {
            eprintln!(
                "hubbar-node: refusing to bind non-loopback address {} without HUBBAR_NODE_TOKEN (pass --allow-unauthenticated to override)",
                config.bind
            );
            std::process::exit(2);
        }
    }

    let mut sys = System::new_all();
    let mut network = NetworkMeter::new();
    let mut disks = DiskMeter::default();
    thread::sleep(Duration::from_millis(250));
    let initial = collect_snapshot(
        &mut sys,
        &mut network,
        &mut disks,
        config.hostname_override.as_deref(),
    );

    // Keep 7 days of rolling history, adding to the JSONL file every 60s.
    let mut history = match &config.history_file {
        Some(path) => HistoryRing::load_from_file(path, 7.0 * 86_400.0, 60.0),
        None => HistoryRing::new(7.0 * 86_400.0, 60.0),
    };
    history.push(
        MachineSample::from(&initial),
        config.history_file.as_deref(),
    );

    let state = Arc::new(RwLock::new(SharedState {
        snapshot: initial,
        history,
    }));

    let sampler_state = Arc::clone(&state);
    let history_file = config.history_file.clone();
    let hostname_override = config.hostname_override.clone();
    let interval = Duration::from_secs(config.interval_secs);

    thread::spawn(move || loop {
        thread::sleep(interval);
        let snap = collect_snapshot(
            &mut sys,
            &mut network,
            &mut disks,
            hostname_override.as_deref(),
        );
        let sample = MachineSample::from(&snap);
        let action = {
            let mut guard = sampler_state.write().unwrap_or_else(|e| e.into_inner());
            let action = guard.history.push_memory(sample, history_file.is_some());
            guard.snapshot = snap;
            action
        };
        if let Some(ref path) = history_file {
            match execute_persist_action(&action, path) {
                Ok(()) => {
                    let mut guard = sampler_state.write().unwrap_or_else(|e| e.into_inner());
                    guard.history.mark_persisted(&action);
                }
                Err(e) => eprintln!("hubbar-node: failed to persist history: {e}"),
            }
        }
    });

    // They are kept beside the history, and not at all without one.
    let requests = config
        .history_file
        .as_deref()
        .map(|history| Arc::new(history.with_file_name("requests.sqlite")));
    if let (Some(file), Some(home)) = (requests.clone(), env::var_os("HOME")) {
        thread::spawn(move || keep_requests(&file, &Places::of(Path::new(&home))));
    }

    let listener = TcpListener::bind(&config.bind).unwrap_or_else(|e| {
        eprintln!("hubbar-node: failed to bind {}: {e}", config.bind);
        std::process::exit(1);
    });
    eprintln!(
        "hubbar-node {} listening on http://{} (auth: {})",
        env!("CARGO_PKG_VERSION"),
        config.bind,
        if config.token.is_some() {
            "bearer"
        } else {
            "open"
        }
    );

    let token = config.token.map(Arc::new);
    let active_connections = Arc::new(AtomicUsize::new(0));
    for incoming in listener.incoming().flatten() {
        let prev = active_connections.fetch_add(1, Ordering::AcqRel);
        if prev >= MAX_CONCURRENT_CONNECTIONS {
            active_connections.fetch_sub(1, Ordering::AcqRel);
            let mut stream = incoming;
            let busy = HttpResponse::error(
                503,
                "Service Unavailable",
                "Too many concurrent connections",
            );
            let _ = stream.write_all(busy.to_wire().as_bytes());
            continue;
        }
        let s = Arc::clone(&state);
        let t = token.clone();
        let r = requests.clone();
        let guard = ConnectionGuard(Arc::clone(&active_connections));
        thread::spawn(move || handle_client(incoming, s, t, r, guard));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sorts_by_memory_largest_first_keeping_ties_in_order() {
        let proc = |pid: u32, memory_bytes: u64| ProcessMetric {
            pid,
            name: format!("p{pid}"),
            cpu_percent: 0.0,
            memory_bytes,
            project: None,
            t3_thread_id: None,
        };
        let mut procs = vec![proc(1, 100), proc(2, 300), proc(3, 100), proc(4, 200)];
        sort_by_memory(&mut procs);
        let pids: Vec<u32> = procs.iter().map(|p| p.pid).collect();
        assert_eq!(pids, vec![2, 4, 1, 3]);
    }
}
