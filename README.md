# hubbar

A macOS menu bar app for AI engineering: track subscription quotas (CLIProxyAPI + Antigravity CLI with local self-bookkeeping), monitor physical & remote machines (with T3 Code thread resource correlation), and meter cloud API credits. What it shows is decided by small programs that you can read, and that your agents can write.

hubbar learns your usual days from your own history (request logs or self-bookkept quota samples) and plays them forward to the next reset or `$0` runway, so you always know whether you can push harder or should slow down.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/dark/program-usage">
  <img alt="A menu: how freely you can work, and why" src="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/light/program-usage" width="420">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/dark/programs-code">
  <img alt="The window: a menu beside the code that made it, with the value of every word" src="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/light/programs-code" width="840">
</picture>

## What it does

- **Multi-Provider Quotas + Self-Bookkeeping**: Connect [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI) hubs (with optional Usage Keeper history) alongside local CLI providers like **Antigravity (`agy usage --json`)**. For quota-only providers without request logs, hubbar persists high-precision quota snapshots in SQLite and derives hourly percent deltas directly into the same `TypicalDays` Monte Carlo forecasting engine.
- **Menu bar items from programs**: every item is a small text file with rules, memory and history of its own. AI agents write them well, and `hubbarctl` teaches them how, explains why something shows, draws it off screen and takes changes back. See [docs/programs.md](docs/programs.md).
- **Look into anything**: click any part of a menu to see why it says that, and follow it down through the code. Point at a word to see its value, and click it to go to where it is made.
- **Connections**: everything hubbar reads on one page, with what waits for you on top. Agents can add connections with fields of their own and hand over keys, but never read one back. A key only goes to the address you gave it for.
- **Budgets**: say which accounts count together and what takes over when they run out, on the CLI Proxy tile or with `hubbarctl budgets`.
- **Cross-Platform Machine Monitor (`agent/`, `hubbar-node`)**: Install the lightweight Rust binary on your Mac and Linux machines to expose live CPU, memory, load, rolling 7-day history, top processes, and **T3 Code worktree/thread resource correlation** over HTTP + Bearer token (Tailscale/LAN).
- **Cloud Credits Metering**: Track remaining prepaid credits, daily burn, runway forecasts, and API key / model / task breakdowns across **OpenRouter**, **Anthropic Admin API**, **OpenAI Organization Costs API**, **OpenCode**, **Google**, and **Claude**, backed by a local SQLite top-up ledger.

## Keyboard

In a menu, `⌘,` looks into it, `⌘R` reads everything now, `⌘Q` quits and `Esc` closes it. From any app you can open the menu, open the window or refresh. These are off until you pick keys for them, with the keyboard button at the top right of the window.

## Build

hubbar needs macOS 26 and Xcode. With [devenv](https://devenv.sh):

```sh
devenv shell -- run-app      # build and open build/Hubbar.app
devenv shell -- test         # Swift unit tests
```

To build and test the Rust machine monitoring agent (`agent/`):

```sh
devenv shell -- test-agent
devenv shell -- build-agent
HUBBAR_NODE_TOKEN="your-secret" ./agent/target/release/hubbar-node --bind 0.0.0.0:9410
```

## Tests

| What it proves | Where it goes | Run it |
| --- | --- | --- |
| Logic without a view: parsing, forecasts, config | `Tests/HubbarCoreTests` | `test` |
| What a view says and how big it is | `Tests/HubbarUITests/Rendering` | `test` |
| What pressing something does | `Tests/HubbarUITests/Interaction` | `test` |
| How it looks, for a person to judge | `Sources/HubbarLook/Stills` | `still` |

```sh
devenv shell -- test                              # every test, in seconds once built
devenv shell -- test --filter ConnectionsPageTests    # one suite, or one test
devenv shell -- still connections-budgets         # one still, light and dark, into build/look
swift run HubbarLook list                         # the names of all stills
```

- **Shared data**: `Sample` is the one sample everything draws.
- **Finding things**: `Screen` finds elements by identifier, words or tooltip, waits for them with a time limit, and presses them. It needs no window on screen.
- **Keys** go in a suite inside `KeyTests`, which runs one test at a time because only one window has the keyboard. `screen.press(.refresh)` sends the real keys to the test's own window. The keys of a menu live in `MenuKeys.swift`.
- **Adding a still** is one line in `Stills/ProgramStills.swift`.
- **Tests never disturb**: their windows are never on screen, take no focus and make no sound.

`fearlezz run` proves a change with all of this (`fearlezz.toml`). The pictures in this README come from `HubbarLook`; CI draws them on every change.
