use hubbar_node::{
    aggregate_t3_threads, correlate_t3_worktree, now_unix, route_request, HistoryRing,
    MachineSample, MachineSnapshot, ProcessMetric,
};
use std::env;
use std::io::{BufRead, BufReader, Write};
use std::net::{TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::{Arc, RwLock};
use std::thread;
use std::time::Duration;
use sysinfo::{ProcessesToUpdate, System};

struct Config {
    bind: String,
    token: Option<String>,
    interval_secs: u64,
    history_file: Option<PathBuf>,
    hostname_override: Option<String>,
}

impl Config {
    fn from_args() -> Self {
        let mut bind = env::var("HUBBAR_NODE_BIND").unwrap_or_else(|_| "127.0.0.1:9410".to_string());
        let mut token = env::var("HUBBAR_NODE_TOKEN").ok().filter(|t| !t.is_empty());
        let mut interval_secs = env::var("HUBBAR_NODE_INTERVAL")
            .ok()
            .and_then(|s| s.parse().ok())
            .unwrap_or(5);
        let mut history_file = env::var("HUBBAR_NODE_HISTORY").ok().map(PathBuf::from).or_else(|| {
            env::var("HOME").ok().map(|h| {
                PathBuf::from(h)
                    .join(".local/share/hubbar-node")
                    .join("history.jsonl")
            })
        });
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
                "--interval" => {
                    if let Some(v) = args.next().and_then(|s| s.parse().ok()) {
                        interval_secs = v;
                    }
                }
                "--history-file" => {
                    if let Some(v) = args.next() {
                        history_file = if v == "none" { None } else { Some(PathBuf::from(v)) };
                    }
                }
                "--name" => {
                    if let Some(v) = args.next() {
                        hostname_override = Some(v);
                    }
                }
                "--help" | "-h" => {
                    println!(
                        "hubbar-node {}\n\nUsage: hubbar-node [OPTIONS]\n  --bind <ADDR>           Bind address (default 127.0.0.1:9410)\n  --token <SECRET>        Require Bearer token (or HUBBAR_NODE_TOKEN)\n  --interval <SECS>       Sampling interval in seconds (default 5)\n  --history-file <PATH>   JSONL history path, or 'none'\n  --name <HOSTNAME>       Override reported machine hostname",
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
            interval_secs: interval_secs.max(1),
            history_file,
            hostname_override,
        }
    }
}

fn collect_snapshot(sys: &mut System, hostname_override: Option<&str>) -> MachineSnapshot {
    sys.refresh_cpu_usage();
    sys.refresh_memory();
    sys.refresh_processes(ProcessesToUpdate::All, true);

    let hostname = hostname_override
        .map(ToString::to_string)
        .or_else(System::host_name)
        .unwrap_or_else(|| "unknown".to_string());
    let load = System::load_average();
    let cores = sys.cpus().len().max(1);

    let mut all_procs: Vec<ProcessMetric> = sys
        .processes()
        .iter()
        .map(|(pid, proc)| {
            let cwd_str = proc.cwd().map(|p| p.to_string_lossy().into_owned());
            let cmd_joined = proc
                .cmd()
                .iter()
                .map(|s| s.to_string_lossy())
                .collect::<Vec<_>>()
                .join(" ");
            let correlated = cwd_str
                .as_deref()
                .and_then(correlate_t3_worktree)
                .or_else(|| correlate_t3_worktree(&cmd_joined));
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

    all_procs.sort_by(|a, b| b.memory_bytes.cmp(&a.memory_bytes));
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
    }
}

struct SharedState {
    snapshot: MachineSnapshot,
    history: HistoryRing,
}

fn handle_client(mut stream: TcpStream, state: Arc<RwLock<SharedState>>, token: Option<Arc<String>>) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));

    let mut reader = BufReader::new(&stream);
    let mut request_line = String::new();
    if reader.read_line(&mut request_line).is_err() || request_line.is_empty() {
        return;
    }
    let mut parts = request_line.split_whitespace();
    let method = parts.next().unwrap_or("");
    let target = parts.next().unwrap_or("/");

    let mut auth_header: Option<String> = None;
    loop {
        let mut header = String::new();
        match reader.read_line(&mut header) {
            Ok(0) | Err(_) => break,
            Ok(_) => {
                let trimmed = header.trim();
                if trimmed.is_empty() {
                    break;
                }
                if let Some((k, v)) = trimmed.split_once(':') {
                    if k.eq_ignore_ascii_case("authorization") {
                        auth_header = Some(v.trim().to_string());
                    }
                }
            }
        }
    }

    let response = {
        let guard = state.read().unwrap();
        route_request(
            method,
            target,
            auth_header.as_deref(),
            token.as_deref().map(String::as_str),
            &guard.snapshot,
            &guard.history,
        )
    };
    let _ = stream.write_all(response.to_wire().as_bytes());
}

fn main() {
    let config = Config::from_args();
    let mut sys = System::new_all();
    thread::sleep(Duration::from_millis(250));
    let initial = collect_snapshot(&mut sys, config.hostname_override.as_deref());

    // Keep 7 days of rolling history, persisting to JSONL every 60s.
    let mut history = match &config.history_file {
        Some(path) => HistoryRing::load_from_file(path, 7.0 * 86_400.0, 60.0),
        None => HistoryRing::new(7.0 * 86_400.0, 60.0),
    };
    history.push(MachineSample::from(&initial), config.history_file.as_deref());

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
        let snap = collect_snapshot(&mut sys, hostname_override.as_deref());
        let sample = MachineSample::from(&snap);
        if let Ok(mut guard) = sampler_state.write() {
            guard.history.push(sample, history_file.as_deref());
            guard.snapshot = snap;
        }
    });

    let listener = TcpListener::bind(&config.bind).unwrap_or_else(|e| {
        eprintln!("hubbar-node: failed to bind {}: {e}", config.bind);
        std::process::exit(1);
    });
    eprintln!(
        "hubbar-node {} listening on http://{} (auth: {})",
        env!("CARGO_PKG_VERSION"),
        config.bind,
        if config.token.is_some() { "bearer" } else { "open" }
    );

    let token = config.token.map(Arc::new);
    for incoming in listener.incoming().flatten() {
        let s = Arc::clone(&state);
        let t = token.clone();
        thread::spawn(move || handle_client(incoming, s, t));
    }
}
