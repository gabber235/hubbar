# Programs

A program decides what a menu bar item shows, and what opens under it. It is a text file in hubbar's own small language, mostly written by an AI agent and always open to inspection. Programs run beside the studio's items, and can take their place. Without any, hubbar is what it was.

## For an agent

`hubbarctl` teaches itself. Start with `hubbarctl help`, then `hubbarctl learn`. The loop:

```sh
hubbarctl connections                      # what there is to read
hubbarctl example machines > new.hub       # or: hubbarctl get NAME > new.hub
hubbarctl check new.hub                    # builds? what does it ask for, remember, show?
hubbarctl draw new.hub new.png --on NAME   # on what the app recorded, or on a file you write
hubbarctl explain new.hub bar.machines --on NAME
hubbarctl apply NAME new.hub --base VERSION
hubbarctl undo NAME
```

To look for yourself: right click a program's item and choose **Look Into**. The Programs window draws the program as boxes and wires, tells what each value is and which rule gave it, goes back in time through what was recorded, and lets you change one number, time or word without touching the text.

`hubbarctl move` writes a studio item as a program. `--apply` runs it in that item's place, and `--back` shows the studio's item again; the item itself stays in the studio either way. It tells what the program shows another way. With `--as NAME` the program gets another name.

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

- **`machines`**: every machine set up in the studio, by name, as `hubbar-node` answers.
- **`accounts`**: every account of your hubs, with `hub`, `provider`, and `usage` and `resets` exactly as the provider answers. Names of fields hubbar does not know elsewhere are there too.
- **`budgets`**, **`credits`**, **`usage`** and **`machine-history`**: what hubbar itself worked out and keeps, such as forecasts, spending, the past weeks per account and a machine's last 6 hours. Read from memory and disk, so asking often costs nothing outside.
- **Your own**, in `connections.json`:

```json
{
  "weather": { "url": "https://api.example.com/now", "headers": { "Authorization": "Bearer {secret}" } },
  "notes": { "file": "~/notes.json" },
  "sites": { "each": { "blog": { "url": "https://blog.example.com/health" }, "shop": { "url": "https://shop.example.com/health" } } }
}
```

A `file` is a JSON file on this Mac, for what a script or another app writes down. `{secret}` is the password of the Keychain item with service `com.seamlezz.hubbar` and account `connection:weather`. For a part of an `each` the account is `connection:sites.blog`.

Everything that reads the same address shares one answer, the studio included, so a second program asks nobody a second time.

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
- **`{secret}`** is the password of the Keychain item with service `com.seamlezz.hubbar` and account `action:machine.restart`.
- **`open`** (an https address) and **`copy`** (text) need no `url`. `refresh` needs no permission.
- What came of it goes back to the program and into its recording, so a replay shows it without doing it again.

## What always holds

- **The same recording gives the same result.** `Sources/HubbarProgram` has no clock, network, files or randomness. Time comes in as moments, and `now(every:)` stands still between its steps, so looking or pressing in between can't tip a decision.
- **What the app did can be replayed.** A recording begins with the program's text and what it remembered, followed by every reply, failure, press and tick, and by the menu opening and closing for a program that looks at that.
- **Missing, failed and zero stay apart**, up to the screen. One machine that does not answer fails alone.
- **Memory belongs to a name.** What a `for` keeps for an entry goes when its list comes without it, and stays when the list can't be read.
- **Every program ends.** There is no recursion, and its size, depth and lists are limited.
- **Nobody's work is written over.** `apply` needs the version you started from, and `undo` refuses when the file was changed by hand since.
- **Nothing is done without a press and a permission.** Replays, drawings and the Programs window can't do anything at all: they have nothing to do it with.

When the same program and recording would come to give something else, raise `Recording.Start.semantics`.

## The code

One rule is behind most choices here: **the runtime knows no best machine, no right fallback and no dashboard**. Its words are small and general, and everything with an opinion is a function in `Library/*.hub` that anyone can read, copy and change. So:

- **A language of its own**, and no WebAssembly, scripts or packages in a configuration. It is what makes every program end, every decision explainable and every capability something the person gave.
- **The text is the program.** The Programs window draws it and changes a value in it, and keeps nothing of its own that could drift.
- **What nobody looked at can't have changed anything.** Whether a menu is open reaches a program only as an event in its recording, `menu_open`.
- **Only what can have changed is worked out again**, since a program with a forecast takes about 15 ms whole and an ordinary moment under 1 ms. It gives the same as working out all of it.

| Module | What it does |
| --- | --- |
| `HubbarProgram` | The language, the graph it builds, working it out, explaining, and the libraries in `Library/*.hub` |
| `HubbarHost` | Connections, actions, waking, recording, storing, undoing, moving studio items |
| `HubbarUI/Programs` | Draws a surface, for the app and for pictures alike, and the Programs window |
| `HubbarCLI` | `hubbarctl` |
| `Hubbar/ProgramItems` | The menu bar items and their menus |

## Open

- **Actions without a press**, such as a restart when a disk is full. Nobody decided that a program may do this.
- **The studio's items as programs from the start**, so there is one way to describe an item instead of two. `hubbarctl move` is the bridge until then.
- **Grids where one view spans several columns**, and menus that unfold with a movement instead of at once.
