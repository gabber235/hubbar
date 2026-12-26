# hubbar

A macOS menu bar studio for AI engineering: track subscription quotas (CLIProxyAPI + Antigravity CLI with local self-bookkeeping), monitor physical & remote machines (with T3 Code thread resource correlation), and meter cloud API credits, all wired together on one unified infinite canvas.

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
- **Cross-Platform Machine Monitor (`agent/`, `hubbar-node`)**: Install the lightweight Rust binary on your Mac and Linux machines to expose live CPU, memory, load, rolling 7-day history, top processes, and **T3 Code worktree/thread resource correlation** over HTTP + Bearer token (Tailscale/LAN).
- **Cloud Credits Metering**: Track remaining prepaid credits, daily burn, runway forecasts, and API key / model / task breakdowns across **OpenRouter**, **Anthropic Admin API**, **OpenAI Organization Costs API**, **OpenCode**, **Google**, and **Claude**, backed by a local SQLite top-up ledger.

## Keyboard

Everything in the studio and the menus works without a mouse. Press `?` in the studio for every shortcut. The ones to start with:

| Keys | What they do |
| --- | --- |
| Arrows, `Tab` | Go to the next box, step into its blocks |
| `Return`, `Shift Return`, `Esc` | Open, rename, close |
| `⌘K` | Find a box or do anything |
| `⌘N`, `⌘B`, `⌘L` | Add anything, add a block, link |
| `Option` with an arrow | Move what is picked |
| `⌘Z` | Undo, one step at a time |

- **Pick several** with `Shift` and a click, `Shift` and a drag, or `Shift` and an arrow. A right click lists what you can do.
- **In a menu** the arrows go through the rows and show their details; `Return` shows a row in the studio.
- **From any app** you can open the menu, open the studio or refresh. These are off until you pick keys for them, under "From anywhere" in the list of shortcuts.

## Programs

For anything the studio can't do, a menu bar item can run a **program**: a small text file that says what to show, with rules, memory and history of its own. AI agents write them well, and `hubbarctl` teaches them how, explains why something shows, draws it off screen and takes changes back. Right click such an item to look into it: what every value is, which rule gave it, and what it was before. `hubbarctl move` turns an item of the studio into a program. See [docs/programs.md](docs/programs.md).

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
| Logic without a view: parsing, forecasts, config, layout | `Tests/HubbarCoreTests` | `test` |
| What the views are fed: settings, wires, drags as math | `Tests/HubbarUITests/Models` | `test` |
| What a view says and how big it is | `Tests/HubbarUITests/Rendering` | `test` |
| What pressing something does | `Tests/HubbarUITests/Interaction` | `test` |
| What only real events prove: drags, scrolls, keys, right clicks, clicks in text | `Sources/HubbarLook/Plays` | `play` |
| How it looks, for a person to judge | `Sources/HubbarLook/Stills` | `still` |

```sh
devenv shell -- test                              # every test, in seconds once built
devenv shell -- test --filter StudioPressTests    # one suite, or one test
devenv shell -- play                              # every play; `play menu find` for some
devenv shell -- still studio-canvas               # one still, light and dark, into build/look
devenv shell -- film menu                         # one play, its steps as a film in build/look
swift run HubbarLook list                         # the names of all stills and plays
```

- **Shared data**: `Sample` is the one sample everything draws. `Sample.small` is a second, smaller setup with a failing machine and low credits. `StudioStage` holds a studio's editable state; check that, not pixels.
- **Finding things**: `Screen` finds elements by identifier, words or tooltip, waits for them with a time limit, and presses them. It needs no window on screen. Name something with `.findable("name")` in the app when its words are not enough.
- **Keys** go in a suite inside `KeyTests`, which runs one test at a time because only one window has the keyboard. `screen.press(.undo)` sends the real keys of a shortcut to the test's own window. All shortcuts live in one table, `Shortcuts.swift`.
- **Right click menus** never open for real in a play or a test: `player.choose("Rename")` picks a line instead.
- **Adding a still** is one line in `Stills/MenuStills.swift` or `Stills/StudioStills.swift`.
- **Plays never disturb**: their window stays behind every other one, never takes focus, ignores your pointer and makes no sound. A key nothing handles fails the play. With `film` the window draws itself after each step, so nothing records your screen and no permission is needed.

`fearlezz run` proves a change with all of this (`fearlezz.toml`). The pictures in this README come from `HubbarLook`; CI draws them on every change.
