import Foundation
import Testing
@testable import HubbarProgram

/// What holds for every program, and for a program as a whole: its map, its adjustments, its loops.
struct WholeProgramTests {
    // MARK: Fast is the same as whole

    /// Replies that come and go, presses of whatever is on screen, a zone that changes and ticks.
    private func isTheSame(_ graph: Graph, sources: [String: @Sendable (Int) -> JSON], moments: Int = 220) throws {
        var random = Seeded(state: 7), runtime = Runtime(graph), at = 1_766_700_000.0
        for number in 0 ..< moments {
            at += Double(random.next(upTo: 9))
            var moment = Moment(at: at, zone: number == 0 ? "Europe/Amsterdam" : number == 150 ? "Asia/Tokyo" : nil)
            let buttons = runtime.state.buttons
            switch random.next(upTo: 6) {
            case 0 where !buttons.isEmpty:
                let button = buttons[random.next(upTo: buttons.count)]
                moment.press = .init(button.press, about: button.about)
            case 1: for source in graph.sources.keys { moment.failures[source] = "timed out" }
            case 2, 3: break
            case 4 where !runtime.state.waiting.isEmpty: moment.results = runtime.state.waiting.map { .init(id: $0, reply: .flag(true)) }
            default: for source in graph.sources.keys { moment.replies[source] = sources[source]?(number) ?? .object([:]) }
            }
            var afresh = Runtime(graph, from: runtime.state)
            let whole = try afresh.advance(to: moment), fast = try runtime.advance(to: moment)
            #expect(fast == whole, "moment \(number)")
            #expect(runtime.state == afresh.state, "state after moment \(number)")
            if fast != whole { return }
        }
    }

    @Test func `working out only what changed gives what working out everything gives`() throws {
        let names = ["Atlas", "Forge", "Barn"]
        try isTheSame(machinesProgram.compile(), sources: ["machines": { number in
            .object(Dictionary(uniqueKeysWithValues: names.enumerated().filter { ($0.offset + number) % 4 != 0 }.map { ($0.element, $0.offset == number % 7 ? .failed("timed out") : machine(cpu: Double(number * 13 % 100), memory: Double((number / 3 + $0.offset * 31) % 100))) }))
        }])
    }

    @Test(arguments: Lesson.all) func `and so in every lesson`(lesson: Lesson) throws {
        let moments = try Recording(lesson.recording).moments, graph = try compile(lesson.program)
        var sources: [String: @Sendable (Int) -> JSON] = [:]
        for source in graph.sources.keys {
            let replies = moments.compactMap { $0.replies[source] }
            if !replies.isEmpty { sources[source] = { replies[$0 % replies.count] } }
        }
        try isTheSame(graph, sources: sources)
    }

    // MARK: Loops that carry

    @Test func `a loop hands on what it carries, entry by entry`() throws {
        #expect(try shown("""
        let rows = for name, item in source("s", every: 1m) carry left = 10, spent = 0 {
          let wanted = number(item, "n")
          let served = choose { "enough" if wanted <= left: wanted else "what is left": left }
          carry left = left - served
          carry spent = spent + served
          give served: served, left: left
        }
        show "bar.x" = label("{} {} {}", at(rows, 0, "served"), at(rows, 1, "served"), at(rows, 2, "left"))
        """, #"{"at": 0, "replies": {"s": {"a": {"n": 4}, "b": {"n": 9}, "c": {"n": 1}}}}"#) == ["[4 6 0]"])
    }

    @Test func `the GitHub example tells how the runs stand, and asks to open one without doing it`() throws {
        func run(_ id: Int, _ status: String, _ conclusion: String) -> String {
            #"{"id": \#(id), "name": "CI", "display_title": "Change \#(id)", "head_branch": "main", "status": "\#(status)", "conclusion": \#(conclusion), "html_url": "https://github.test/\#(id)"}"#
        }
        let done = run(1, "completed", "\"success\"")
        let simulation = try Simulation(ProgramText(name: "runs", text: #require(Library.examples["runs"])).compile(), Recording("""
        {"at": 0, "replies": {"runs": {"workflow_runs": [\(done)]}}}
        {"at": 60, "replies": {"runs": {"workflow_runs": [\(run(2, "in_progress", "null")), \(done)]}}}
        {"at": 120, "replies": {"runs": {"workflow_runs": [\(run(2, "completed", "\"failure\"")), \(done)]}}}
        {"at": 130, "press": {"button": "open", "about": "2"}}
        {"at": 180, "failures": {"runs": "timed out"}}
        """))
        let steps = simulation.steps
        #expect(steps.map { $0.frame["bar.runs"]?.spoken } == ["success", "running", "failure", "failure", "Runs ?"])
        #expect(steps.map { $0.frame.notices.map(\.body) } == [[], [], ["Change 2"], [], []])
        #expect(steps[3].frame.asking?.request.description == "open(url: https://github.test/2)")
    }

    /// What it starts with, and what it carries on from outside, changes nothing in the list itself.
    @Test(arguments: ["carry left = start { carry left = left - 1  give left: left }", "carry left = 0 { carry left = start  give left: left }"])
    func `a loop is gone through again when what it carries comes in differently`(loop: String) throws {
        let graph = try compile("""
        let start = number(source("s", every: 1m), "n")
        let rows = for name, row in steps(2) \(loop)
        show "bar.x" = label("{}", last(rows, "left"))
        """)
        let moments = [10.0, 50].enumerated().map { Moment(at: Double($0.offset), replies: ["s": .object(["n": .number($0.element)])]) }
        let frames = try Runtime.replay(graph, moments), afresh = try moments.map { try Runtime.replay(graph, [$0])[0] }
        #expect(frames.map { $0["bar.x"] } == afresh.map { $0["bar.x"] })
        #expect(frames[0]["bar.x"] != frames[1]["bar.x"])
    }

    @Test func `a draw is the same for the same things, and spreads evenly`() throws {
        let simulation = try simulate("""
        let rows = for name, row in steps(400) {
          let x = draw(row.index, "a")
          let other = draw(row.index, "b")
          give x: x, other: other
        }
        show "bar.x" = label("{} {}", average(rows, "x"), quantile(rows, "x", 0.25))
        """, #"{"at": 0}"#)
        let step = try #require(simulation.steps.last), graph = simulation.graph
        // What a forecast drew once it draws again, on any day and any Mac.
        #expect(step.frame.words(for: "bar.x") == "[0.48 0.24]")
        func values(_ name: String) throws -> [Double] { try graph.readings(of: name, in: step.frame).compactMap { if case let .known(.number(number)) = $0.reading { number } else { nil } } }
        let (x, other) = try (values("x"), values("other"))
        #expect(x.count == 400)
        #expect(x != other)
        #expect(x.allSatisfy { (0 ..< 1).contains($0) })
        #expect(abs(x.reduce(0, +) / 400 - 0.5) < 0.06)
    }

    @Test func `clock times are the person's, also after they travel`() throws {
        #expect(try shown("""
        let time = now(every: 1h)
        show "bar.x" = label("{} {} {clock}", weekday(time), hour(time), time)
        """, """
        {"at": 1766739600, "zone": "Europe/Amsterdam"}
        {"at": 1766739600, "zone": "Asia/Tokyo"}
        """) == ["[5 10 10:00]", "[5 18 18:00]"])
    }

    // MARK: The map

    @Test func `the map leads from what is read to what is shown, always to the right`() throws {
        let map = try machinesProgram.compile().map
        let places = Dictionary(uniqueKeysWithValues: map.boxes.map { ($0.id, $0.column) })
        for box in map.boxes { for need in box.needs { #expect(places[need] ?? 99 < box.column, "\(box.name)") } }
        #expect(Set(map.boxes.map { "\($0.column) \($0.row)" }).count == map.boxes.count)
        let bar = try #require(map.boxes.first { $0.name == "bar.machines" })
        let behind = Set(map.boxes.filter { map.behind(bar.id).contains($0.id) }.map(\.name))
        #expect(behind.isSuperset(of: ["machines", "memory", "shown", "pin"]))
        #expect(!behind.contains("menu.machines"))
        #expect(map.boxes.filter { $0.kind == .source }.map(\.name) == ["machines"])
    }

    // MARK: Adjusting

    @Test func `one number changes alone, and nothing else can be written that way`() throws {
        let hold = try #require(machinesProgram.knobs.first { $0.name == "hold of attention" })
        #expect(hold.value == "10s")
        let changed = try machinesProgram.setting(hold.id, to: "25s")
        #expect(changed == machinesProgram.text.replacing("readings, hold: 10s", with: "readings, hold: 25s"))
        for bad in ["25", "fast", "25s)", "1s, gain: 9", ""] { #expect(throws: ProgramError.self) { try machinesProgram.setting(hold.id, to: bad) } }
        let title = try #require(machinesProgram.knobs.first { $0.kind == .text && !$0.value.contains("{") })
        let quoted = ProgramText(name: "x", text: try machinesProgram.setting(title.id, to: "a \"b\" \\ c"))
        #expect(quoted.knobs.first { $0.id == title.id } != nil)
        _ = try quoted.compile()
    }

    // MARK: The libraries

    @Test(arguments: [(use: 1, chance: "0", left: "57"), (use: 30, chance: "100", left: "0")]) func `a forecast follows from the past days it is given`(use: Int, chance: String, left: String) throws {
        // Ten equal days, 40% used, three days to go.
        let days = (1 ... 10).map { #"{"used": \#(use), "whole": true, "weekday": \#(($0 - 1) % 7 + 1)}"# }.joined(separator: ", ")
        #expect(try shown("""
        use "forecast"
        let usage = source("usage", every: 1h)
        let clock = now(every: 1m)
        let rows = futures(list(usage, "days"), 40, 3d, clock)
        show "bar.x" = label("{0} {0}", chance_of_running_out(rows), usually_left(rows))
        """, #"{"at": 0, "zone": "UTC", "replies": {"usage": {"days": [\#(days)]}}}"#) == ["[\(chance) \(left)]"])
    }

    @Test func `every function of a library is told with what it is for`() {
        #expect(Library.functions.filter { $0.library == "std" }.count > 5)
        #expect(Library.functions.first { $0.usage.hasPrefix("toggled(") }?.meaning.hasPrefix("Turned by each press") == true)
    }
}

/// The same numbers every time.
struct Seeded {
    var state: UInt64
    mutating func next(upTo end: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(end))
    }
}
