/// A small job done whole: a program and a recording to try it on. The tests build and run each one,
/// so what an agent learns from works.
public struct Lesson: Sendable {
    public let title: String
    public let about: String
    public let program: String
    public let recording: String

    public static let all: [Lesson] = [
        Lesson(
            title: "show a value",
            about: "Read a number, and say something else when it is missing or could not be read. Start here. bar.NAME is a menu bar item, menu.NAME what opens under it.",
            program: """
            let build = source("build", every: 1m)
            let minutes = number(build, "minutes")
            show "bar.build" = choose {
              "can't read it" if failed(minutes): label("build ?", tone: "warning")
              "never built" if missing(minutes): label("no build", tone: "quiet")
              else "it took": label("{} min", minutes)
            }
            """,
            recording: """
            {"at": 0}
            {"at": 60, "replies": {"build": {"minutes": 7}}}
            {"at": 120, "failures": {"build": "timed out"}}
            """
        ),
        Lesson(
            title: "a list that changes",
            about: "One row for each entry of a reply, however many there are. What an entry keeps goes when it leaves the list, and stays when the list can't be read. One entry can fail while the others don't.",
            program: """
            let disks = source("disks", every: 1m)
            let rows = for name, disk in disks {
              let used = number(disk, "used")
              let before = previous("peak", starting: 0)
              let peak = choose { "a new peak" if used > before: used else "as before": before }
              keep "peak" = peak
              give used: used, line: label("{} {}%, at most {}%", name, used, peak)
            }
            show "bar.disks" = label("fullest: {}", highest(rows, "used"))
            show "menu.disks" = views(sorted(rows, "used"), "line")
            """,
            recording: """
            {"at": 0, "replies": {"disks": {"home": {"used": 40}, "media": {"used": 90}}}}
            {"at": 60, "replies": {"disks": {"home": {"used": 35}, "media": {"$failed": "timed out"}}}}
            {"at": 120, "replies": {"disks": {"home": {"used": 35}}}}
            """
        ),
        Lesson(
            title: "a list inside each entry",
            about: "A for inside a for. by: names the entries of a plain list by a field. A reply that is a list itself has the path \"\".",
            program: """
            let machines = source("machines", every: 10s)
            let rows = for name, machine in machines {
              let disks = for mount, disk in list(machine, "disks", by: "mount") {
                let used = number(disk, "used")
                give used: used, line: label("{} {}%", mount, used, style: "small")
              }
              give fullest: most(disks, "used"), card: card([label("{}", name, style: "strong"), views(disks, "line")])
            }
            show "bar.disks" = label("{}%", most(rows, "fullest"))
            show "menu.disks" = views(rows, "card", as: "columns")
            """,
            recording: """
            {"at": 0, "replies": {"machines": {"one": {"disks": [{"mount": "/", "used": 40}, {"mount": "/data", "used": 71}]}, "two": {"disks": []}}}}
            """
        ),
        Lesson(
            title: "a button that remembers",
            about: "Press to unfold and fold, per entry. A press counts only for a button that was on screen. toggled comes from the std library.",
            program: """
            use "std"
            let notes = source("notes", every: 1h)
            let rows = for name, note in notes {
              let open = toggled("open", pressed("fold", name))
              let body = choose { "unfolded" if open: label("{}", text(note, "text")) else "folded": hidden("folded") }
              give card: card([button("Fold", press: "fold", about: name), body], active: open)
            }
            show "bar.notes" = label("{} notes", count(rows))
            show "menu.notes" = views(rows, "card")
            """,
            recording: """
            {"at": 0, "replies": {"notes": {"today": {"text": "water the plants"}}}}
            {"at": 5, "press": {"button": "fold", "about": "today"}}
            {"at": 5, "press": {"button": "fold", "about": "yesterday"}}
            """
        ),
        Lesson(
            title: "look back over time",
            about: "history holds the readings of a number. average, least, most, first, last, trend, count and chart take one. A press or a tick in between adds no reading.",
            program: """
            let disk = source("disk", every: 1m)
            let used = number(disk, "used")
            let recent = history("used", used, over: 1h, every: 1m)
            let left = (100 - used) / trend(recent)
            show "bar.disk" = choose {
              "too early to say" if not known(left): label("{}%", used)
              "not filling up" if left <= 0: label("{}%", used)
              else "filling up": label("full in {duration}", left, tone: "warning")
            }
            show "menu.disk" = column([label("usually {}%", average(recent)), chart(recent)])
            """,
            recording: """
            {"at": 0, "replies": {"disk": {"used": 40}}}
            {"at": 60, "replies": {"disk": {"used": 41}}}
            {"at": 120, "replies": {"disk": {"used": 42}}}
            """
        ),
        Lesson(
            title: "say how old it is",
            about: "A countdown or an age needs now(every:), which also wakes the program. Without it nothing happens between replies.",
            program: """
            let probe = source("probe", every: 1m)
            let age = now(every: 1m) - replied(probe)
            show "bar.probe" = choose {
              "never answered" if missing(age): label("probe ?", tone: "quiet")
              "gone quiet" if age >= 5m: label("no news for {duration}", age, tone: "warning")
              else "recent": label("probe ok")
            }
            """,
            recording: """
            {"at": 0, "replies": {"probe": {}}}
            {"at": 420}
            """
        ),
        Lesson(
            title: "let different things compete",
            about: "A table puts things that are not alike in one list, each with a priority of its own making. attention shows the most pressing and gives the rest a turn.",
            program: """
            use "std"
            let quota = source("quota", every: 1m)
            let build = source("build", every: 1m)
            let left = number(quota, "left")
            let broken = flag(build, "broken")
            let things = table {
              "quota" give score: 100 - left, view: label("{}% left", left)
              "build" give score: choose { "broken" if broken: 80 else "fine": 0 }, view: label("build")
            }
            let shown = attention("bar", things, hold: 30s, gain: 0)
            show "bar.now" = pick(shown, things, "view")
            """,
            recording: """
            {"at": 0, "replies": {"quota": {"left": 70}, "build": {"broken": false}}}
            {"at": 60, "replies": {"build": {"broken": true}}}
            """
        ),
        Lesson(
            title: "do something",
            about: "A button can carry a request, such as restarting a machine. hubbar does it only for a press, only when the person allowed this program that action, and asks first unless they said otherwise: see hubbarctl actions. waiting is true until it is done, answer is what came of it. A replay never does anything; its recording has the results.",
            program: """
            let machines = source("machines", every: 10s)
            let rows = for name, machine in machines {
              let done = answer("restart", name)
              let next = choose {
                "it is being done" if waiting("restart", name): label("restarting", tone: "quiet")
                "it did not work" if failed(done): label("{}", reason(done), tone: "warning")
                else "it can be asked": button("Restart", press: "restart", about: name, asks: request("machine.restart", machine: name))
              }
              give row: row([label("{}", name), spacer(), next])
            }
            show "bar.machines" = label("{} machines", count(rows))
            show "menu.machines" = views(rows, "row")
            """,
            recording: """
            {"at": 0, "replies": {"machines": {"one": {}, "two": {}}}}
            {"at": 3, "press": {"button": "restart", "about": "one"}}
            {"at": 5, "results": [{"id": 1, "problem": "nobody answered"}]}
            """
        ),
        Lesson(
            title: "tell the person",
            about: "A message is a notification. It is told once when its when: becomes true and again only after it was false, so choose a when: that does not flutter.",
            program: """
            let disk = source("disk", every: 1m)
            let used = number(disk, "used")
            show "notify.disk" = message("The disk is almost full", words("{0}% is used", used), when: used >= 95)
            show "bar.disk" = label("{0}%", used)
            """,
            recording: """
            {"at": 0, "replies": {"disk": {"used": 90}}}
            {"at": 60, "replies": {"disk": {"used": 96}}}
            {"at": 120, "replies": {"disk": {"used": 97}}}
            """
        ),
        Lesson(
            title: "go through a list with a running total",
            about: "carry hands a value from each entry to the next, in the order of the list. Here each job takes from what is left of the hour. steps(24) is a list to go through when there is none.",
            program: """
            let jobs = source("jobs", every: 1m)
            let rows = for name, job in jobs carry left = 60 {
              let wanted = number(job, "minutes")
              let fits = wanted <= left
              carry left = choose { "it fits" if fits: left - wanted else "it waits": left }
              give waits: not fits, line: label("{} {}", name, choose { "it fits" if fits: "now" else "it does not": "later" })
            }
            show "bar.jobs" = label("{} later", count(only(rows, "waits")))
            show "menu.jobs" = views(rows, "line")
            """,
            recording: """
            {"at": 0, "replies": {"jobs": {"backup": {"minutes": 40}, "clean": {"minutes": 30}, "index": {"minutes": 15}}}}
            """
        ),
        Lesson(
            title: "draw a logo or icon of your own",
            about: "hubbar has no logos; drawing shows any shape you give it. Copy the d of the path out of an SVG of one color, and the last number of its viewBox as size:. A function keeps it in one place, and in lib/logos.hub every program can have it with use \"logos\".",
            program: """
            let boats = source("boats", every: 1m)
            func mark(kind) {
              choose {
                "it sails" if kind == "sail": drawing("M11 2v13H3zM13 5l7 10h-7zM2 17h20l-3 5H5z", size: 24, says: "Sailing")
                else "no drawing of it": label("{}", kind, tone: "quiet")
              }
            }
            let rows = for name, boat in boats { give line: row([mark(text(boat, "kind")), label("{}", name)]) }
            show "bar.boats" = views(rows, "line", as: "row")
            """,
            recording: """
            {"at": 0, "replies": {"boats": {"Swift": {"kind": "sail"}, "Tug": {"kind": "motor"}}}}
            """
        ),
        Lesson(
            title: "a forecast by chance",
            about: "draw gives a number from 0 to 1 that is always the same for the same things, so a forecast can try many futures and still replay. This plays 50 weeks of days drawn from the past. The forecast library does it for your real usage: hubbarctl example forecast.",
            program: """
            let past = source("past", every: 1h)
            let days = for place, day in list(past, "days") { give used: number(day, "used") }
            let left = 100 - number(past, "used")
            let futures = for name, future in steps(50) {
              let week = for day, step in steps(7) { give used: at(days, floor(draw(future.index, step.index) * count(days)), "used") }
              give out: sum(week, "used") > left
            }
            let chance = count(only(futures, "out")) / count(futures) * 100
            show "bar.past" = label("{0}% likely to run out", chance)
            """,
            recording: """
            {"at": 0, "replies": {"past": {"used": 40, "days": [{"used": 2}, {"used": 9}, {"used": 14}]}}}
            """
        ),
    ]
}
