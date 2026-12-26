import Foundation
import HubbarCore
import HubbarHost
import HubbarProgram
import HubbarUI
import SwiftUI

// MARK: Finding out

private let language = """
A program is text that says what to show, given what sources reply. hubbar works it out again at every
reply, press and step of now(every:). It can't reach anything itself.

  use "std"                       functions from a library
  let x = ...                     a value; names are given once
  func f(a, b = 2) { ... }        a function; its last line is what it gives
  choose { "why" if x > 3: a  else "why not": b }     every case says its reason, which explain prints
  for name, item in list { ... give score: s, card: c }      rows, one per entry; row.score in a later for
  table { "a" give score: 1  "b" give score: 2 }      rows written out
  for name, item in list carry left = 100 { ... carry left = left - n }   each entry goes on from the one before
  keep "slot" = ...               remembered until the next moment; read it with previous
  show "bar.NAME" = ...           the menu bar item; show "menu.NAME" = ... opens under it
  show "notify.NAME" = message(...)   told once, when its when: becomes true
  10s 5m 2h 1d                    seconds; // starts a comment

A value can be known, missing (not reported) or failed (couldn't be read). Both pass on through
whatever uses them, so nothing turns into 0 by itself. Ask with known, missing and failed.

Nothing here has a side effect. A button may carry a request, which hubbar does only when the person
allowed this program that action and pressed; see: hubbarctl actions.

Libraries: std has the helpers, blocks draws what the studio's blocks do, forecast plays the days
ahead. Read one with: hubbarctl example blocks. Your own go in ~/.config/hubbar/programs/lib/NAME.hub.

A recording has one moment as JSON per line:
  {"at": 0, "replies": {"SOURCE": ...}}   {"at": 5, "failures": {"SOURCE": "timed out"}}
  {"at": 6, "same": ["SOURCE"]}   it replied what it did before
  {"at": 7, "press": {"button": "pin", "about": "a name"}}   {"at": 9}
  {"at": 8, "results": [{"id": 1, "reply": {}}]}   what came of the first request   {"at": 0, "zone": "Europe/Amsterdam"}
  {"at": 9, "open": ["NAME"]}   from now on the menu under that item is open, for menu_open
"""

func learn(_ words: String, json: Bool) throws {
    struct Told: Encodable {
        struct Word: Encodable { let name, usage, meaning: String }
        struct Lesson: Encodable { let title, about, program, recording: String }
        let words: [Word]
        let functions: [Word]
        let lessons: [Lesson]
    }
    let wanted = words.lowercased().split(separator: " ").map(String.init)
    func fits(_ text: String) -> Bool { wanted.allSatisfy(text.lowercased().contains) }
    let found = Word.all.filter { fits("\($0.name) \($0.usage) \($0.meaning)") }
    let functions = Library.functions.filter { fits("\($0.library) \($0.usage) \($0.meaning)") }
    let lessons = Lesson.all.filter { fits("\($0.title) \($0.about) \($0.program)") }
    if json {
        return try sayJSON(Told(words: found.map { .init(name: $0.name, usage: $0.usage, meaning: $0.meaning) }, functions: functions.map { .init(name: $0.library, usage: $0.usage, meaning: $0.meaning) }, lessons: lessons.map { .init(title: $0.title, about: $0.about, program: $0.program, recording: $0.recording) }))
    }
    if wanted.isEmpty {
        say(language)
        say("\nLessons, each a whole program to try. For one: learn and some of its words")
        say(Lesson.all.map { "  \($0.title): \($0.about)" }.joined(separator: "\n"))
        say("\nWords")
        say(Word.all.map { "  \($0.usage)" }.joined(separator: "\n"))
        say("\nFunctions of the libraries. What one does: learn and its name")
        for library in ["std", "blocks", "forecast"] { say("  \(library): \(Library.functions.filter { $0.library == library }.map { String($0.usage.prefix { $0 != "(" }) }.joined(separator: " "))") }
        return
    }
    guard !found.isEmpty || !functions.isEmpty || !lessons.isEmpty else { throw ProgramError("nothing about \"\(words)\". Try fewer words, or learn alone") }
    for word in found { say("\(word.usage)\n  \(word.meaning)") }
    for function in functions { say("\(function.usage)   from use \"\(function.library)\"\(function.meaning.isEmpty ? "" : "\n  \(function.meaning)")") }
    for lesson in lessons { say("\n== \(lesson.title)\n\(lesson.about)\n\nprogram:\n\(lesson.program)\n\nrecording:\n\(lesson.recording)") }
}

func status(_ name: String) -> String {
    do {
        let program = try shelf.store.program(name), graph = try program.compile()
        let head = "\(name), version \(ProgramStore.version(program.text)), shows \(graph.surfaces.joined(separator: " "))"
        guard let recording = try shelf.store.recorder(name).recording(), let last = recording.moments.last?.at ?? recording.start?.state.at else { return "\(head)\n  never ran" }
        let running = recording.start?.program == program ? "" : ", with another text than it has now"
        return "\(head)\n  last ran \(clock(last))\(running)"
    } catch { return "\(name)\n  PROBLEM \(error)" }
}

/// What a reply holds, from the newest recording that has one.
func shape(of source: String) throws -> String {
    var newest: (at: Double, reply: JSON)?
    for name in shelf.store.names() {
        guard let recording = try? shelf.store.recorder(name).recording() else { continue }
        // One that has not changed for long is only in what the program held at the start.
        let held = recording.start.flatMap { start in start.state.reply(of: source).map { (at: start.state.at ?? 0, reply: $0) } }
        let last = recording.moments.last { $0.replies[source] != nil }.flatMap { moment in moment.replies[source].map { (at: moment.at, reply: $0) } }
        if let found = last ?? held, found.at > newest?.at ?? 0 { newest = found }
    }
    guard let newest else { throw ProgramError("no program has recorded a reply of \"\(source)\" yet. Apply a small one that asks for it, and look again") }
    func lines(_ json: JSON, _ indent: String) -> [String] {
        switch json {
        case let .object(fields):
            fields.sorted { $0.key < $1.key }.flatMap { name, value in
                switch value {
                case .object, .list: ["\(indent)\(name):"] + lines(value, indent + "  ")
                default: ["\(indent)\(name): \(lines(value, "").joined())"]
                }
            }
        case let .list(items): ["\(indent)a list of \(items.count)" + (items.isEmpty ? "" : ", the first:")] + (items.first.map { lines($0, indent + "  ") } ?? [])
        case .null: ["\(indent)nothing"]
        case let .flag(flag): ["\(indent)\(flag)"]
        case let .number(number): ["\(indent)\(number)"]
        case let .text(text): ["\(indent)\"\(text.prefix(80))\""]
        case let .failed(problem): ["\(indent)FAILED \(problem)"]
        }
    }
    return "\(source) at \(clock(newest.at))\n" + lines(newest.reply, "  ").joined(separator: "\n")
}

// MARK: Following a recording

func replay(_ run: Simulation, json: Bool) throws {
    struct Line: Encodable {
        let at: Double
        let happened: String
        let shows: [String: String]
        let refused: String?
        let asks: String?
        let tells: [String]
    }
    let lines = run.changes.map { step in
        Line(at: step.moment.at, happened: happened(step.moment), shows: Dictionary(uniqueKeysWithValues: run.graph.surfaces.map { ($0, step.frame.words(for: $0)) }), refused: step.frame.refused, asks: step.frame.asking?.request.description, tells: step.frame.notices.map { "\($0.title): \($0.body)" })
    }
    if json { return try sayJSON(lines) }
    var before: [String: String] = [:]
    for line in lines {
        let changed = line.shows.filter { before[$0.key] != $0.value }.sorted { $0.key < $1.key }
        before = line.shows
        if changed.isEmpty, line.refused == nil, line.asks == nil, line.tells.isEmpty, line.happened == "tick" { continue }
        say("\(clock(line.at)): \(line.happened)")
        if let refused = line.refused { say("  did nothing: \(refused)") }
        if let asks = line.asks { say("  asks for \(asks), which a replay never does") }
        for told in line.tells { say("  tells you \"\(told)\", which a replay never does") }
        for (surface, view) in changed { say("  \(surface) = \(view)") }
    }
}

func trace(_ run: Simulation, _ name: String, _ path: [String], json: Bool) throws {
    struct Line: Encodable { let at: Double, value: String, happened: String }
    var lines: [Line] = [], before: String?
    for step in run.steps {
        let readings = try run.graph.readings(of: name, in: step.frame)
        let value = readings.first { $0.path == path }?.reading.description ?? "no such entry"
        if value != before { lines.append(Line(at: step.moment.at, value: value, happened: happened(step.moment))) }
        before = value
    }
    if lines.allSatisfy({ $0.value == "no such entry" }) {
        let paths = try run.graph.readings(of: name, in: run.step(at: "end").frame).map { Graph.words($0.path) }
        throw ProgramError("there never was such an entry of \"\(name)\". Now there is: \(paths.joined(separator: ", "))")
    }
    if json { return try sayJSON(lines) }
    for line in lines { say("\(clock(line.at)): \(line.value)  (\(line.happened))") }
}

struct Checked: Encodable {
    let fingerprint: String, asksFor: [String: Double], couldRequest: [String], shows: [String]

    init(_ graph: HubbarProgram.Graph) {
        (fingerprint, asksFor, couldRequest, shows) = (graph.fingerprint, graph.sources, graph.actions, graph.surfaces)
    }
}

struct Difference: Encodable { let at: Double, surface: String, before: String, now: String }

func told(_ differences: [Difference]) -> String {
    let most = 20, lines = differences.prefix(most).map { "\(clock($0.at)) \($0.surface): \($0.before)\n    now  \($0.now)" }
    return (lines + (differences.count > most ? ["and \(differences.count - most) more"] : [])).joined(separator: "\n")
}

/// The moments from which two programs show something else, one per surface and change.
func compare(_ one: ProgramText, _ other: ProgramText, _ recording: Recording) throws -> [Difference] {
    let runs = try [one, other].map { try Simulation($0.compile(), recording) }
    let surfaces = Set(runs.flatMap(\.graph.surfaces)).sorted()
    // Both also wake by themselves, at times that can differ, so they are laid side by side by time.
    var places = [0, 0], shown = [[String: String]](repeating: [:], count: 2), found: [Difference] = [], told: [String: [String]] = [:]
    while true {
        let next = (0 ..< 2).filter { places[$0] < runs[$0].steps.count }
        guard let soonest = next.map({ runs[$0].steps[places[$0]].moment.at }).min() else { break }
        for index in 0 ..< 2 {
            while places[index] < runs[index].steps.count, runs[index].steps[places[index]].moment.at == soonest {
                let frame = runs[index].steps[places[index]].frame
                for surface in surfaces { shown[index][surface] = runs[index].graph.surfaces.contains(surface) ? frame.words(for: surface) : "not shown" }
                places[index] += 1
            }
        }
        for surface in surfaces where shown[0][surface] != shown[1][surface] {
            let words = shown.map { $0[surface] ?? "" }
            if told[surface] != words { found.append(Difference(at: soonest, surface: surface, before: words[0], now: words[1])) }
            told[surface] = words
        }
        for surface in surfaces where shown[0][surface] == shown[1][surface] { told[surface] = nil }
    }
    return found
}

// MARK: Seeing it

private func surfaces(_ run: Simulation, _ step: Simulation.Step) -> [String: HubbarProgram.View] {
    Dictionary(uniqueKeysWithValues: run.graph.surfaces.compactMap { name in step.frame[name].map { (name, $0) } })
}

func draw(_ run: Simulation, at time: String, isLight: Bool, details: Bool, to file: String) throws {
    let step = try run.step(at: time)
    guard let png = ProgramPicture.png(surfaces(run, step), caption: "\(clock(step.moment.at)): \(happened(step.moment))", isLight ? .light : .dark, details: details) else { throw ProgramError("the picture came out empty") }
    try png.write(to: URL(filePath: file), options: .withoutOverwriting)
}

func film(_ run: Simulation, isLight: Bool, to file: String) async throws {
    guard !FileManager.default.fileExists(atPath: file) else { throw ProgramError("there is a file already", at: file) }
    var before: [String: HubbarProgram.View]?
    let steps = run.changes.filter { step in
        defer { before = surfaces(run, step) }
        return surfaces(run, step) != before || step.moment.press != nil
    }
    guard steps.count <= 600 else { throw ProgramError("this would be \(steps.count) pictures, more than 600. Use a shorter recording") }
    let size = ProgramPicture.size(steps.map { surfaces(run, $0) })
    let film = try PictureFilm(to: URL(filePath: file), size: CGSize(width: size.width * 2, height: size.height * 2))
    for step in steps {
        guard let png = ProgramPicture.png(surfaces(run, step), caption: "\(clock(step.moment.at)): \(happened(step.moment))", isLight ? .light : .dark, size: size) else { throw ProgramError("a picture came out empty") }
        try await film.show(png, for: 1)
    }
    try await film.finish()
}

// MARK: Changing what runs

func apply(_ name: String, _ file: String, base: String?, on: String?, dry: Bool) throws {
    let text = try Shelf.text(file)
    let program = try ProgramStore.program(text, named: name, libraries: shelf.store.folder.appending(path: "lib"))
    let graph = try program.compile()
    if let now = try shelf.store.text(name) {
        // A program that is broken now can only get better, so that doesn't stand in the way.
        let old = try shelf.store.program(name)
        if (try? old.compile()) == nil { say("the program there now does not build, so there is nothing to compare with") } else if let recording = try shelf.past(on: on, of: name, by: [old.compile(), graph]) {
            let differences = try compare(old, program, recording)
            say(differences.isEmpty ? "shows the same as before on the recording" : "on the recording, before and now:\n" + told(differences))
            if let state = try shelf.store.recorder(name).recording().flatMap({ try? Simulation.end(of: $0, old.compile()) }) {
                let lost = Runtime.forgotten(from: state, by: graph)
                if !lost.isEmpty { say("forgets: \(lost.joined(separator: ", "))") }
            }
        } else if on != nil { throw ProgramError("nothing is recorded of \"\(on ?? "")\"") } else { say("nothing is recorded yet to compare on") }
        if base == nil, !dry { throw ProgramError("\"\(name)\" exists. Say which version you started from: --base \(ProgramStore.version(now)) is what is there now") }
    }
    if dry { return say("nothing was changed") }
    try shelf.store.apply(text, to: name, base: base)
    say("\(name) is now version \(ProgramStore.version(text)). To go back: hubbarctl undo \(name)")
}

/// Lists what can be adjusted in a program, or changes one of those and nothing else.
func adjust(_ name: String, _ change: [String]) throws {
    let program = try shelf.store.program(name)
    guard !change.isEmpty else {
        return say(program.knobs.map { "\($0.id)  \($0.name) = \($0.value)" }.joined(separator: "\n"))
    }
    guard change.count == 2 else { throw WrongUse(words: "adjust takes a place such as 12:8 and a value") }
    let text = try program.setting(change[0], to: change[1])
    _ = try ProgramText(name: name, text: text, libraries: program.libraries).compile()
    try shelf.store.apply(text, to: name, base: ProgramStore.version(program.text))
    say("\(name) is now version \(ProgramStore.version(text)). To go back: hubbarctl undo \(name)")
}

let allowing = """
What a program may have done is written by you in ~/.config/hubbar/actions.json, such as:
  {"machine.restart": {"programs": ["machines"], "url": "https://example.com/{machine}/restart",
    "headers": {"Authorization": "Bearer {secret}"}, "only": {"machine": ["forge"]}, "ask": "Restart {machine}?"}}
A button then asks for it with: button("Restart", press: "restart", about: name, asks: request("machine.restart", machine: name))
You are asked before it is done, unless ask is false. {secret} comes from the Keychain item with service
com.seamlezz.hubbar and account action:machine.restart. "open" (url:) and "copy" (text:) need no url.
"""

/// Writes an item of the studio as a program, and lets the one stand in for the other.
func move(_ wanted: [String], apply: Bool, back: Bool, as other: String?) throws {
    let all = LayoutMove.all(try LayoutStore().load(), try ConfigStore().load().sources), instead = try shelf.store.instead()
    guard let name = wanted.first else {
        return say(all.map { "\($0.name)\(instead[$0.item].map { ", which the program \($0) stands in for" } ?? "")" }.joined(separator: "\n"))
    }
    guard let move = all.first(where: { $0.name == name || $0.item == name }) else { throw ProgramError("the studio has no item \"\(name)\". There is: \(all.map(\.name).joined(separator: " "))") }
    if back {
        try shelf.store.setInstead(nil, of: move.item)
        return say("the studio's \(move.name) shows itself again\(instead[move.item].map { ". The program \($0) stays, too" } ?? "")")
    }
    _ = try ProgramText(name: move.name, text: move.text).compile()
    if apply {
        let name = other ?? move.name, known = try shelf.store.text(name)
        if let known, known != move.text { throw ProgramError("there is another program \"\(name)\" already. Give this one another name with --as NAME") }
        if known == nil { try shelf.store.apply(move.text, to: name, base: nil) }
        try shelf.store.setInstead(name, of: move.item)
        say("the program \(name) now stands in for the studio's item. To go back: hubbarctl move \(move.name) --back")
    } else { say(move.text) }
    for left in Set(move.leftOut).sorted() { note("not the same: \(left)") }
}
