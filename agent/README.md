# hubbar-node

Lightweight cross-platform Rust machine telemetry agent for **hubbar**.

Samples CPU, per-core load, memory, swap, how full each disk is, network speed, how busy the GPU is, top CPU/memory processes, and correlates active processes to **T3 Code worktree threads** (`~/.t3/worktrees/<project>/<thread-id>`). Maintains a rolling 7-day history in JSONL and serves an authenticated HTTP JSON API.

## Build & Run

```sh
devenv shell -- build-agent

# Bind on your Tailscale / LAN interface with a bearer token from the environment:
HUBBAR_NODE_TOKEN="your-secret-token" ./agent/target/release/hubbar-node \
  --bind 0.0.0.0:9410 \
  --interval 5
```

Configure via environment variables:
- `HUBBAR_NODE_BIND` (default `127.0.0.1:9410`; non-loopback binds require `HUBBAR_NODE_TOKEN` unless `--allow-unauthenticated` is passed)
- `HUBBAR_NODE_TOKEN` (bearer secret required for everything but `/v1/health`)
- `HUBBAR_NODE_INTERVAL` (default `5` seconds)
- `HUBBAR_NODE_HISTORY` (default `~/.local/share/hubbar-node/history.jsonl`, or `none`)
- `HUBBAR_NODE_NAME` (override reported hostname)

## Endpoints

- `GET /v1/health`: liveness, version, hostname, uptime
- `GET /v1/snapshot`: current CPU, memory, swap, load, disks (read once a minute, each with `mount_point`, `total_bytes` and `available_bytes`; system volumes, disks under 1 GiB and second mounts of the same disk are left out), `network` (`received_bytes_per_second` and `sent_bytes_per_second`, summed over the network cards and worked out between two samples; loopback, tunnels, bridges, bonds, VLANs and the links of containers and virtual machines are left out, so each byte counts once), `gpus` (each with its `name` and `percent`, and `memory_used_bytes` and `memory_total_bytes` when it has memory of its own; Apple silicon, and AMD cards on Linux; one whose driver does not tell is left out), top CPU/memory processes, and T3 Code thread breakdown
- `GET /v1/history?hours=24&max_points=180`: rolling historical time series
- `GET /v1/runs?since=2026-12-01T00:00:00Z&changed=2026-12-21T09:00:00Z`: the runs of T3 Code's agents on this machine that began after `since`, with the thread each was for, its times and token counts, and never a message. `changed` leaves out what ended before it. `waiting` tells which threads go on by themselves later, and `kind` for what: `task` (a command it lets run, which is never told), `checks` or `merge` (of the pull request in `about`), or `helper`
- `GET /v1/requests?since=UNIX&after=N`: every request Claude Code and Codex made on this machine in the past 22 days, from their own logs: the model, the T3 Code thread it was for, whether a helper made it, and its token counts by kind, never a message. At most 20,000 at a time; `after` takes the `last` of the answer before. `complete` is false while the logs are read for the first time. They are read once a minute, only what is new, and kept in `requests.sqlite` beside the history file (not at all when `HUBBAR_NODE_HISTORY` is `none`)
