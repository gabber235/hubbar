import Foundation
import HubbarHost
import HubbarProgram
import HubbarUI

let help = """
hubbarctl: read, write and try hubbar's programs, which decide what its menu bar items show.
Nothing here opens a window, takes focus or performs an action.

Find out
  learn [WORDS]              lessons and words about something, such as: learn button
  example [NAME]             a whole program to start from
  connections                what a program can ask for with source(...), and what each still needs
  actions                    what programs may have done, and how to allow it
  shape SOURCE               what a source's last recorded reply looks like
Look at what runs
  programs                   every program, with whether it builds and when it last ran
  get NAME                   its text; its version goes to the error output
Understand a program
  check PROGRAM              whether it builds, and what it asks for, remembers and shows
  plan PROGRAM               every value it works out
  replay PROGRAM             what it shows at each moment something changed
  inspect PROGRAM            every named value
  explain PROGRAM NAME [ENTRY...]   why a value or a surface is what it is
  trace PROGRAM NAME [ENTRY...]     when one value changed, and to what
  compare ONE OTHER          where two programs show something else
See it, drawn off screen
  draw PROGRAM FILE.png [--light] [--hover]   --hover also draws what opens beside
  film PROGRAM FILE.mp4 [--light]   each change for a second
Set up what is read. The running app does it, and puts keys into the Keychain
  connect NAME FIELD=VALUE...    fills in fields of a connection
  connect --new KIND FIELD=VALUE...   adds a machine, cliProxy, antigravity or cloudCredits
  secret NAME [FIELD]        keeps the key that comes in through a pipe. Nothing can read it back
  ask NAME [--wait SECONDS]  asks the person to fill in what is missing, and waits for it
  learn connections          how to write one of your own, with its own fields
Change what runs
  apply NAME FILE.hub [--base VERSION]   tells what changes on the recording, then changes it
  undo NAME                  takes the last apply back
  adjust NAME [LINE:COLUMN VALUE]   its numbers, times and texts, and changing just one of them
  move [ITEM]                an item of the studio written as a program; without ITEM, which there are
    --apply [--as NAME]      runs it in place of that item, which stays in the studio
    --back                   shows the studio's item again

PROGRAM is the name of one that is there, or a .hub file.
--on FILE or NAME   the recording to use. Without it: what the app recorded of the program of that name.
--at TIME           the moment, for inspect, explain and draw: seconds, #3 for the third, or end, which is usual.
--dry               apply only tells.
--json              for check, replay, inspect, explain, trace, compare and learn.
Exit: 0 fine, 1 a problem, or compare found a difference, 2 wrong use.
To change something: get it into a file, edit, check, compare, draw, then apply with --base.
"""

func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }
func note(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

func sayJSON(_ value: some Encodable) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
    say(String(decoding: try encoder.encode(value), as: UTF8.self))
}

/// Seconds as they are written in a recording. The app's are dates, so those also get a time of day.
func clock(_ time: Double) -> String {
    let plain = time == time.rounded() && abs(time) < 1e15 ? String(Int64(time)) : String(format: "%.3f", time)
    return time > 1e9 ? "\(plain) (\(Date(timeIntervalSince1970: time).formatted(date: .omitted, time: .standard)))" : plain
}

func happened(_ moment: Moment) -> String {
    if let press = moment.press { return "pressed \(press.button)\(press.about.map { " for \($0)" } ?? "")" }
    let words = moment.same.union(moment.replies.keys).sorted().map { "\($0) replied" } + moment.failures.sorted { $0.key < $1.key }.map { "\($0.key) failed: \($0.value)" }
        + (moment.open.map { [$0.isEmpty ? "menu closed" : "menu opened: \($0.sorted().joined(separator: ", "))"] } ?? [])
        + moment.results.map { "request \($0.id) \($0.problem.map { "failed: \($0)" } ?? ($0.reply == nil ? "was not wanted" : "was done"))" }
    return words.isEmpty ? "tick" : words.joined(separator: ", ")
}

let shelf = Shelf()

/// Runs one command and gives its exit code.
func run(_ command: String, _ typed: [String]) async throws -> Int32 {
    func arguments(_ options: Set<String> = [], _ switches: Set<String> = []) throws -> Arguments { try Arguments(typed, options: options, switches: switches) }
    func simulation(_ arguments: Arguments, _ program: ProgramText, onlyEnd: Bool = false) throws -> Simulation {
        try Simulation(program.compile(), shelf.recording(on: arguments["on"], for: program, onlyEnd: onlyEnd))
    }

    switch command {
    case "learn":
        var given = try arguments([], ["json"])
        let words = given.rest().joined(separator: " ")
        if words == "connections" { say(connecting) } else { try learn(words, json: given.has("json")) }
    case "example":
        var given = try arguments()
        guard let name = given.rest().first else {
            say("programs: \(Library.examples.keys.sorted().joined(separator: " "))\nlibraries: \(Library.standard.keys.sorted().joined(separator: " "))")
            return 0
        }
        guard let text = Library.examples[name] ?? Library.standard[name] else { throw ProgramError("there is no example \"\(name)\". There is: \((Array(Library.examples.keys) + Library.standard.keys).sorted().joined(separator: " "))") }
        say(text)
    case "connections":
        let given = try arguments([], ["json"])
        try given.end()
        try await connections(json: given.has("json"))
    case "connect":
        var given = try arguments(["new"])
        let kind = given["new"], name = try kind ?? given.next("the name of a connection")
        try connect(name, isNew: kind != nil, given.rest())
    case "secret":
        var given = try arguments()
        let name = try given.next("the name of a connection"), field = given.rest()
        guard field.count < 2 else { throw WrongUse(words: "a key is never typed after the command, where others can see it. Send it through a pipe") }
        try secret(name, field.first)
    case "ask":
        var given = try arguments(["wait"])
        let name = try given.next("the name of a connection")
        try given.end()
        guard let wait = Double(given["wait"] ?? "600"), (0 ... 86_400).contains(wait) else { throw WrongUse(words: "--wait needs a number of seconds") }
        return try await ask(name, wait: wait)
    case "actions":
        try arguments().end()
        let all = try await Actions().list()
        say(all.isEmpty ? "nothing is allowed yet, except request(\"refresh\"), which reads a program's own sources again" : all.map { "\($0.name): \($0.about)" }.joined(separator: "\n"))
        say("\n" + allowing)
    case "adjust":
        var given = try arguments()
        try adjust(given.next("the name of a program"), given.rest())
    case "move":
        var given = try arguments(["as"], ["apply", "back"])
        try move(given.rest(), apply: given.has("apply"), back: given.has("back"), as: given["as"])
    case "shape":
        var given = try arguments()
        let source = try given.next("the name of a source")
        try given.end()
        try say(shape(of: source))
    case "programs":
        try arguments().end()
        say(shelf.store.names().isEmpty ? "none yet. Start with: hubbarctl example machines" : shelf.store.names().map(status).joined(separator: "\n"))
    case "get":
        var given = try arguments()
        let name = try given.next("the name of a program")
        try given.end()
        let text = try shelf.store.program(name).text
        FileHandle.standardOutput.write(Data(text.utf8))
        note("version \(ProgramStore.version(text))")
    case "check":
        var given = try arguments([], ["json"])
        let graph = try shelf.program(given.next("a program")).compile()
        try given.end()
        if given.has("json") { try sayJSON(Checked(graph)) } else { say(graph.summary) }
    case "plan":
        var given = try arguments()
        let graph = try shelf.program(given.next("a program")).compile()
        try given.end()
        say(graph.plan)
    case "replay":
        var given = try arguments(["on"], ["json"])
        let program = try shelf.program(given.next("a program"))
        try given.end()
        try replay(simulation(given, program), json: given.has("json"))
    case "inspect":
        var given = try arguments(["on", "at"], ["json"])
        let program = try shelf.program(given.next("a program"))
        try given.end()
        let run = try simulation(given, program, onlyEnd: given["at"] ?? "end" == "end"), step = try run.step(at: given["at"] ?? "end")
        let values = run.graph.askable.flatMap { name in
            // A name used twice is listed by explain, which says how to tell them apart.
            ((try? run.graph.readings(of: name, in: step.frame)) ?? []).map { (name + Graph.bracketed($0.path), $0.reading.description) }
        }
        if given.has("json") { try sayJSON(Dictionary(values) { first, _ in first }) } else {
            say("at \(clock(step.moment.at)): \(happened(step.moment))\n" + values.map { "  \($0.0) = \($0.1)" }.joined(separator: "\n"))
        }
    case "explain":
        var given = try arguments(["on", "at"], ["json"])
        let program = try shelf.program(given.next("a program"))
        let name = try given.next("the name of a value or surface")
        let run = try simulation(given, program, onlyEnd: given["at"] ?? "end" == "end"), frame = try run.step(at: given["at"] ?? "end").frame, entry = given.rest()
        if given.has("json") { try sayJSON(run.graph.why(name, entry, in: frame)) } else { say(try run.graph.explain(name, entry, in: frame)) }
    case "trace":
        var given = try arguments(["on"], ["json"])
        let program = try shelf.program(given.next("a program"))
        let name = try given.next("the name of a value or surface")
        try trace(simulation(given, program), name, given.rest(), json: given.has("json"))
    case "compare":
        var given = try arguments(["on"], ["json"])
        let one = try shelf.program(given.next("a program")), other = try shelf.program(given.next("another program"))
        try given.end()
        if try one.compile().fingerprint == other.compile().fingerprint {
            if given.has("json") { try sayJSON([Difference]()) } else { say("the same program") }
            return 0
        }
        let graphs = try [one.compile(), other.compile()]
        guard let recording = try shelf.past(on: given["on"], of: one.name, by: graphs) ?? shelf.past(on: given["on"], of: other.name, by: graphs) else { throw ProgramError("nothing is recorded of either. Give a recording with --on FILE") }
        let differences = try compare(one, other, recording)
        if given.has("json") { try sayJSON(differences) } else { say(differences.isEmpty ? "different programs that show the same on this recording" : told(differences)) }
        return differences.isEmpty ? 0 : 1
    case "draw", "film":
        var given = try command == "draw" ? arguments(["on", "at"], ["light", "hover"]) : arguments(["on"], ["light"])
        let program = try shelf.program(given.next("a program"))
        let file = try given.next("a file to write")
        try given.end()
        guard !FileManager.default.fileExists(atPath: file) else { throw ProgramError("already exists, choose a new name", at: file) }
        let run = try simulation(given, program, onlyEnd: command == "draw" && given["at"] ?? "end" == "end")
        if command == "draw" { try draw(run, at: given["at"] ?? "end", isLight: given.has("light"), details: given.has("hover"), to: file) } else { try await film(run, isLight: given.has("light"), to: file) }
        say(file)
    case "apply":
        var given = try arguments(["base", "on"], ["dry"])
        let name = try given.next("the name of the program"), file = try given.next("a .hub file")
        try given.end()
        try apply(name, file, base: given["base"], on: given["on"], dry: given.has("dry"))
    case "undo":
        var given = try arguments()
        let name = try given.next("the name of a program")
        try given.end()
        let text = try shelf.store.undo(name)
        say(text.map { "\(name) is back at version \(ProgramStore.version($0))" } ?? "\(name) is gone again, as before it was first applied")
    default: throw WrongUse(words: "there is no command \"\(command)\"")
    }
    return 0
}

let typed = Array(CommandLine.arguments.dropFirst())
if typed.isEmpty || ["help", "--help", "-h"].contains(typed[0]) {
    say(help)
    exit(0)
}
do {
    exit(try await run(typed[0], Array(typed.dropFirst())))
} catch let error as WrongUse {
    note("\(error.words). See: hubbarctl help")
    exit(2)
} catch {
    note(String(describing: error))
    exit(1)
}
