# hubbar

A macOS menu bar studio for AI engineering: track subscription quotas (CLIProxyAPI + Antigravity CLI with local self-bookkeeping), monitor physical & remote machines (with T3 Code thread resource correlation), and meter cloud API credits — all wired together on one unified infinite canvas.

hubbar learns your usual days from your own history (request logs or self-bookkept quota samples) and plays them forward to the next reset or `$0` runway, so you always know whether you can push harder or should slow down.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/dark/menu-bar">
  <img alt="The menu bar item" src="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/light/menu-bar" width="360">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/dark/menu">
  <img alt="The menu: the outlook, the days ahead, every pool and account" src="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/light/menu" width="420">
</picture>

## What it does

- **Multi-Provider Quotas + Self-Bookkeeping**: Connect [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI) hubs (with optional Usage Keeper history) alongside local CLI providers like **Antigravity (`agy usage --json`)**. For quota-only providers without request logs, hubbar persists high-precision quota snapshots in SQLite and derives hourly percent deltas directly into the same `TypicalDays` Monte Carlo forecasting engine.
- **Multiple Menu Bar Items, Multi-Column & Swipeable Panes, Named Hover Panels**: Spawn as many independent macOS menu bar items as you want (e.g. one for AI quotas, one for machines, one for cloud credits). Build wide side-by-side multi-column dashboards or swipeable multi-page menus, and attach custom hover submenu panels to any list.
- **Unified Infinite Canvas Studio**: Configure every Source, Pool (with visual overflow chains), Menu Bar Item, Column/Page, and Hover Panel together on one pan/zoom canvas with live Bezier wires and inline Keychain-backed settings.
- **Cross-Platform Machine Monitor (`agent/` — `hubbar-node`)**: Install the lightweight Rust binary on your Mac and Linux machines to expose live CPU, memory, load, rolling 7-day history, top processes, and **T3 Code worktree/thread resource correlation** over HTTP + Bearer token (Tailscale/LAN).
- **Cloud Credits Metering**: Track remaining prepaid credits, daily burn, runway forecasts, and API key / model / task breakdowns across **OpenRouter**, **Anthropic Admin API**, **OpenAI Organization Costs API**, **OpenCode**, **Google**, and **Claude**, backed by a local SQLite top-up ledger.

## Build

hubbar needs macOS 26 and Xcode. With [devenv](https://devenv.sh):

```sh
devenv shell -- run-app      # build and open build/Hubbar.app
devenv shell -- test         # Swift unit tests
```

To build and run the Rust machine monitoring agent (`agent/`):

```sh
cargo test --manifest-path agent/Cargo.toml
cargo build --release --manifest-path agent/Cargo.toml
./agent/target/release/hubbar-node --bind 0.0.0.0:9410 --token "your-secret"
```

The pictures in this README come from `HubbarLook`, which draws the app offscreen from fixed sample data; CI renders them on every change.
