# hubbar

A macOS menu bar app for a [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI) hub. It answers one question while you work: can I use more right now, or should I slow down?

hubbar learns your usual days from your own history and plays them forward to the next reset, so it can tell you how much room you will likely have to spare, or when a pool will run out.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/dark/menu-bar">
  <img alt="The menu bar item" src="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/light/menu-bar" width="360">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/dark/menu">
  <img alt="The menu: the outlook, the days ahead, every pool and account" src="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/light/menu" width="420">
</picture>

## What it shows

- **Pools**: accounts grouped the way you use them, each with how much is used, what your usual days would still take, and what is left to spare.
- **Days ahead**: what each day until the reset usually takes.
- **Accounts**: every account with its plan and a ring per quota window.
- **A pop-up per pool** with its own outlook, when you hover a pool.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/dark/hover-claude">
  <img alt="The pop-up over a pool" src="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/light/hover-claude" width="420">
</picture>

## Make it yours

The menu bar, the menu and the pop-up are built from blocks. Arrange them in Settings like icons on a phone, and pick for each block what it counts and how it draws it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/dark/editor-selected">
  <img alt="The layout editor with a block selected" src="https://fearlezz.seamlezz.net/showcase/gabber235/hubbar/look/light/editor-selected" width="720">
</picture>

## Setup

Open Settings, choose **Connection** and enter:

- the hub's address and its **management key**, which hubbar keeps in the macOS Keychain;
- optionally a Usage Keeper address and password: the request history hubbar learns your usual days from. Once it syncs, hubbar also fills in the time before Usage Keeper started from this machine's Claude Code and Codex logs.

## Build

hubbar needs macOS 26 and Xcode. With [devenv](https://devenv.sh):

```sh
devenv shell -- run-app      # build and open build/Hubbar.app
devenv shell -- test         # unit tests
```

The pictures in this README come from `HubbarLook`, which draws the app offscreen from fixed sample data; CI renders them on every change.
