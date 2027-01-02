# Programs

A program decides what a menu bar item shows, and what opens under it. It is a text file in hubbar's own small language, mostly written by an AI agent and always open to inspection. Every item is one. A new hubbar starts with the `usage` example.

## For an agent

`hubbarctl` teaches itself. Start with `hubbarctl help`, then `hubbarctl learn`. The loop:

```sh
hubbarctl connections                      # what there is to read, and what each still needs
hubbarctl example machines > new.hub       # or: hubbarctl get NAME > new.hub
hubbarctl check new.hub                    # builds? what does it ask for, remember, show?
hubbarctl draw new.hub new.png --on NAME   # on what the app recorded, or on a file you write
hubbarctl explain new.hub bar.machines --on NAME
hubbarctl apply NAME new.hub --base VERSION
hubbarctl undo NAME
```

To look for yourself: press **Look Into** under a program's menu, or right click its item. Refresh and Quit are there too. The window has what the program shows on the left. Click any part of it to read why it says that: the rule that applied, in the words the author gave it, and the values it comes from. Each of those leads to its line in the code, where every name shows what it holds under the pointer and a click goes to where it was defined, down to what was read. A number or time that is underlined can be changed in place, with undo, and Look back shows all of it as it was at an earlier moment.

The app contains it, at `Hubbar.app/Contents/Helpers/hubbarctl`. `hubbarctl` never opens a window, takes focus or performs an action. To practise away from what runs, set `HUBBAR_PROGRAMS` and `HUBBAR_PROGRAM_DATA` to other folders.

## Where things are

| What | Where |
| --- | --- |
| Programs, one file each | `~/.config/hubbar/programs/NAME.hub` |
| Your own libraries | `~/.config/hubbar/programs/lib/NAME.hub` |
| Extra connections | `~/.config/hubbar/connections.json` |
| What programs may have done | `~/.config/hubbar/actions.json` |
| Recordings, and what each apply replaced | `~/Library/Application Support/hubbar/programs/NAME/` |

The app looks at the files every two seconds. A changed program takes over with what it remembers. One that does not build leaves the old one running, and its menu says what is wrong.

**Recordings hold what your connections replied**, such as process names and account labels, and what your actions answered, so that a changed program can be tried on the same past. They stay on this Mac, only you can read them, and each program keeps at most two files of about 8 MB. Keys are never in them. A recording goes on when a program changes or hubbar restarts, so there is a past to compare with from the first change on. What the program remembers is written down again every hour, so nothing has to start from the very beginning; a change is tried on the last 20,000 moments.

## Connections

A program names what it wants, and hubbar fetches it. The program never sees an address or a key.

- **`machines`**: every machine you connected, by name, as `hubbar-node` answers.
- **`accounts`**: every account of your hubs, with `hub`, `provider`, and `usage` and `resets` exactly as the provider answers. Names of fields hubbar does not know elsewhere are there too.
- **`budgets`**, **`credits`**, **`usage`** and **`machine-history`**: what hubbar itself worked out and keeps, such as forecasts, spending, the past weeks per account and a machine's last 6 hours of CPU, memory and GPU. Read from memory and disk, so asking often costs nothing outside. Which accounts make up a budget is set on the CLI Proxy tile under Connections, or with `hubbarctl budgets FILE.json`.
- **`work`**: what the agents of T3 Code work on, on this Mac and on every machine whose `hubbar-node` can tell (each with its `machine`, which this Mac leaves out unless it is one of them). `running` has each agent at work with what it `spent`. `waiting` has the threads nothing is at work on now, that go on by themselves once something is done: `for` is `task` (something it lets run), `checks` or `merge` (of the pull request in `about`), or `helper`. `pieces` has the last 80 threads you worked on in the past two weeks, with their helpers and what they cost in the past three, and of the last hour and a half when each was worked on (`times`) and what it took every 3 minutes (`lately`, its own and its helpers' apart). `providers` has all threads together: the `pace` in dollars an hour, what the `next_hour` will probably take, and of the past 7 days the sum (`week`), what it was for (`kinds`) and which threads took `most`. `rates` is what one percent of each limit is worth in dollars. See [What work costs](#what-work-costs).
- **Your own**, in `connections.json`:

```json
{
  "weather": { "url": "https://api.example.com/now", "headers": { "Authorization": "Bearer {secret}" } },
  "notes": { "file": "~/notes.json" },
  "sites": { "each": { "blog": { "url": "https://blog.example.com/health" }, "shop": { "url": "https://shop.example.com/health" } } }
}
```

A `file` is a JSON file on this Mac, for what a script or another app writes down.

**Fields of its own.** Whoever writes a connection can leave places open, and hubbar asks for them on its Connections page:

```json
{
  "weather": {
    "title": "Weather",
    "url": "https://api.example.com/now?city={city}",
    "headers": { "Authorization": "Bearer {key}" },
    "fields": [
      { "name": "city", "label": "City", "value": "Utrecht" },
      { "name": "key", "label": "API key", "secret": true, "help": "https://example.com/keys" }
    ]
  }
}
```

A field may have `choices`, and `"optional": true`. A field at the very start of the `url` is the whole address; anywhere else it is one part and can't become more. `{secret}` without a field is a key called Key.

**Agents set things up through the running app:**

```sh
hubbarctl connect weather city=Delft              # fill in a field
hubbarctl connect --new machine name=forge url=http://forge.example.net:9410
print-the-key | hubbarctl secret weather key      # keep a key, which nothing can read back
hubbarctl ask weather                             # ask the person for what is missing, and wait
```

- **A key is never in a file**, in what `hubbarctl` shows, or in a recording. It goes through a socket only your account can open, and the app puts it into the Keychain.
- **A key belongs to one address**: the scheme, host and port it was given for. When a file or an agent changes that address, the key stays here until you allow it on the Connections page. An agent that gives a new key along may use that one. The same goes for the keys of [actions](#actions), and a server that redirects elsewhere gets no key along.
- **This guards against a changed address, not against everything.** A program that runs as you can still ask macOS for your Keychain, and macOS then asks you.

Everything that reads the same address shares one answer, so a second program asks nobody a second time.

## What work costs

Claude Code and Codex write down every request they make: the model, and how many tokens were new input, read from the cache, written to it or output. `hubbar-node` reads those logs on its machine and knows which thread each request was for, so what a thread took is exact. Hubbar puts the price on each kind of token, as the maker lists it for that version of the model. Writing to the cache for an hour costs more than for 5 minutes, and both are told apart.

A machine whose `hubbar-node` can't tell yet goes by the hub, which knows what each request was charged but not what it was for. A charge then goes to the runs of that provider that were going at that moment, by how fast each reported to use tokens, and `divided` tells how much of the week was. What was for no thread is told apart as `elsewhere`, such as work on a machine hubbar does not know.

What one thread will still use can't be told: on weeks of real use every way to guess it was far off. What all of them take in the coming hour can, from the pace of the last 15 minutes, hour and 3 hours. It comes within twice or half of the truth about 7 times out of 10.

Hubbar and `hubbar-node` read T3 Code's own database for this, and `hubbar-node` the logs of Claude Code and Codex. They keep only thread titles, projects, models, times and token counts, never a message, nor the command a thread waits for. T3 Code does not promise to keep that database as it is. When it changes, `work` fails with words and the rest goes on. **Thread titles, project names, times and costs end up in the recordings** of a program that asks for `work`.

`hubbarctl example usage` shows all of it: how many of your usual days are left, what runs, and what starting something would leave.

## GitHub and a cluster

`hubbarctl example development` has machines, pull requests and a Kubernetes cluster as three pages of one menu. Its `github` and `kubernetes` are files, written by a script of yours that has the login, so hubbar needs no key for them:

```json
{ "github": { "file": "~/.local/state/hubbar/github.json" }, "kubernetes": { "file": "~/.local/state/hubbar/kubernetes.json" } }
```

Each has `at`, the time it was written, and may have `problem` when the last try failed. Write to another file first and move it into place. The fields are those the example reads; `Sources/HubbarSample/SampleWork.swift` has a small one of each. Pull requests open in the browser once `actions.json` allows it: `{ "open": { "programs": ["development"], "ask": false } }`.

## Actions

A program can't do anything by itself. A button may carry `request("machine.restart", machine: name)`, and hubbar does it only when **you pressed it** and **you allowed it** in `actions.json`:

```json
{
  "machine.restart": {
    "programs": ["machines"],
    "url": "https://example.com/{machine}/restart",
    "headers": { "Authorization": "Bearer {secret}" },
    "only": { "machine": ["forge"] },
    "ask": "Restart {machine}?"
  }
}
```

- **`programs`** are the only ones that may. **`only`** limits what a program can fill in, and the host of the address is never one of those things.
- **You are asked first**, in the menu, unless `ask` is `false`. Closing the menu means no.
- **`{secret}`** is a key you give on the Connections page, or an agent with `hubbarctl secret action:machine.restart`.
- **`open`** (an https address) and **`copy`** (text) need no `url`. `refresh` needs no permission.
- What came of it goes back to the program and into its recording, so a replay shows it without doing it again.

## What always holds

- **The same recording gives the same result.** `Sources/HubbarProgram` has no clock, network, files or randomness. Time comes in as moments, and `now(every:)` stands still between its steps, so looking or pressing in between can't tip a decision.
- **What the app did can be replayed.** A recording begins with the program's text and what it remembered, followed by every reply, failure, press and tick, and by the menu opening and closing for a program that looks at that.
- **Missing, failed and zero stay apart**, up to the screen. One machine that does not answer fails alone.
- **Memory belongs to a name.** What a `for` keeps for an entry goes when its list comes without it, and stays when the list can't be read.
- **Every program ends.** There is no recursion, and its size, depth and lists are limited.
- **Nobody's work is written over.** `apply` needs the version you started from, and `undo` refuses when the file was changed by hand since.
- **Nothing is done without a press and a permission.** Replays and drawings can't do anything at all: they have nothing to do it with. The window that looks into a program presses only buttons that ask for nothing, such as the pages of a menu.

When the same program and recording would come to give something else, raise `Recording.Start.semantics`.

## The code

One rule is behind most choices here: **the runtime knows no best machine, no right fallback and no dashboard**. Its words are small and general, and everything with an opinion is a function in `Library/*.hub` that anyone can read, copy and change. So:

- **A language of its own**, and no WebAssembly, scripts or packages in a configuration. It is what makes every program end, every decision explainable and every capability something the person gave.
- **The text is the program.** The window shows it and changes a value in it, and keeps nothing of its own that could drift.
- **What nobody looked at can't have changed anything.** Whether a menu is open reaches a program only as an event in its recording, `menu_open`.
- **Only what can have changed is worked out again**, since a program with a forecast takes about 15 ms whole and an ordinary moment under 1 ms. It gives the same as working out all of it.

| Module | What it does |
| --- | --- |
| `HubbarProgram` | The language, the graph it builds, working it out, explaining, and the libraries in `Library/*.hub` |
| `HubbarHost` | Connections, their keys, the line to `hubbarctl`, actions, waking, recording, storing, undoing |
| `HubbarUI/Programs` | Draws a surface, for the app and for pictures alike, and the window that looks into a program |
| `HubbarCLI` | `hubbarctl` |
| `Hubbar/ProgramItems` | The menu bar items and their menus |

## Open

- **Actions without a press**, such as a restart when a disk is full. Nobody decided that a program may do this.
- **Grids where one view spans several columns**, and menus that unfold with a movement instead of at once.
