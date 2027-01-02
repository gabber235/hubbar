import Foundation
import Testing
@testable import HubbarProgram

struct RuntimeTests {
    // MARK: What is not there

    @Test func `zero, missing, malformed, failed and not asked stay apart`() throws {
        let program = """
        let s = source("s", every: 1m)
        let n = number(s, "a.n")
        show "bar.x" = choose { "failed" if failed(n): label("failed") "missing" if missing(n): label("missing") else "known": label("{}", n) }
        """
        #expect(try shown(program, """
        {"at": 0}
        {"at": 1, "replies": {"s": {"a": {"n": 0}}}}
        {"at": 2, "replies": {"s": {"a": {}}}}
        {"at": 3, "replies": {"s": {"a": {"n": "soon"}}}}
        {"at": 4, "failures": {"s": "timed out"}}
        {"at": 5, "replies": {"s": {"a": {"n": "2450"}}}}
        """) == ["[missing]", "[0]", "[missing]", "[failed]", "[failed]", "[2,450]"])
    }

    @Test func `a choice that meets something it can't tell stops there`() throws {
        let simulation = try simulate("""
        let n = number(source("s", every: 1m), "n")
        show "bar.x" = choose { "high" if n > 5: label("high") else "low": label("low") }
        """, "{\"at\": 0, \"failures\": {\"s\": \"refused\"}}")
        #expect(simulation.steps[0].frame["bar.x"] == .trouble("FAILED can't tell whether \"high\": s: refused"))
        #expect(try simulation.graph.explain("bar.x", in: simulation.steps[0].frame).contains("STUCK \"high\""))
    }

    // MARK: Entries

    private let peaks = """
    let s = source("s", every: 1m)
    let rows = for name, item in s {
      let used = number(item, "used")
      let before = previous("peak", starting: 0)
      let peak = choose { "new" if used > before: used else "as before": before }
      keep "peak" = peak
      give used: used, peak: peak
    }
    show "bar.x" = label("{}", count(rows))
    """

    @Test func `what an entry kept goes when it leaves, and outlives a list or entry that can't be read`() throws {
        let simulation = try simulate(peaks.replacing("label(\"{}\", count(rows))", with: "label(\"{} {}\", count(rows), most(rows, \"peak\"))"), """
        {"at": 0, "replies": {"s": {"a": {"used": 9}, "b": {"used": 5}}}}
        {"at": 1, "failures": {"s": "timed out"}}
        {"at": 2, "replies": {"s": {"a": {"$failed": "timed out"}, "b": {"used": 1}}}}
        {"at": 3, "replies": {"s": {"a": {"used": 1}, "b": {"used": 1}}}}
        {"at": 4, "replies": {"s": {"b": {"used": 1}}}}
        {"at": 5, "replies": {"s": {"a": {"used": 2}, "b": {"used": 1}}}}
        """)
        #expect(try simulation.reading("peak", "a", at: "3") == .known(.number(9)))
        #expect(try simulation.reading("peak", "b", at: "3") == .known(.number(5)))
        #expect(try simulation.reading("peak", "a", at: "5") == .known(.number(2)))
        guard case .failed = try simulation.reading("used", "a", at: "2") else { Issue.record("one failed entry should fail alone"); return }
        #expect(try simulation.reading("used", "b", at: "2") == .known(.number(1)))
    }

    @Test func `entries of a list in a list keep their own, by name and not by place`() throws {
        let simulation = try simulate("""
        let s = source("s", every: 1m)
        let rows = for name, item in s {
          let disks = for mount, disk in list(item, "disks", by: "mount") {
            let seen = previous("seen", starting: 0) + 1
            keep "seen" = seen
            give seen: seen
          }
          give seen: most(disks, "seen")
        }
        show "bar.x" = label("{}", most(rows, "seen"))
        """, """
        {"at": 0, "replies": {"s": {"one": {"disks": [{"mount": "/"}, {"mount": "/data"}]}, "two": {"disks": [{"mount": "/"}]}}}}
        {"at": 1, "replies": {"s": {"one": {"disks": [{"mount": "/data"}]}, "two": {"disks": [{"mount": "/"}]}}}}
        {"at": 2, "replies": {"s": {"one": {"disks": [{"mount": "/"}, {"mount": "/data"}]}}}}
        """)
        let kept = simulation.end.slots["seen"]
        #expect(kept == [["one", "/"]: .number(1), ["one", "/data"]: .number(3)])
    }

    @Test func `a list from outside is gone over for each entry around it, also when it carries`() throws {
        let simulation = try simulate("""
        let s = source("s", every: 1m)
        let rows = for name, item in s {
          let n = number(item, "n")
          let plain = for step, row in steps(2) {
            let seen = previous("seen", starting: 0) + n
            keep "seen" = seen
            give x: seen + row.index
          }
          let carried = for step, row in steps(3) carry so_far = 0 {
            let total = so_far + n
            carry so_far = total
            give total: total
          }
          give text: words("{} {}", sum(plain, "x"), last(carried, "total")), view: label("{} {}", sum(plain, "x"), last(carried, "total"))
        }
        show "bar.x" = views(rows, "view", as: "row")
        """, """
        {"at": 0, "replies": {"s": {"a": {"n": 1}, "b": {"n": 10}}}}
        {"at": 1, "replies": {"s": {"a": {"n": 1}, "b": {"n": 10}}}}
        """)
        #expect(simulation.steps.map { $0.frame["bar.x"]?.description } == ["row([3 3] [21 30])", "row([5 3] [41 30])"])
    }

    @Test func `two entries of one name are refused, not mixed up`() throws {
        #expect(try shown("""
        let rows = for name, item in list(source("s", every: 1m), "", by: "id") { give id: name }
        show "bar.x" = label("{}", count(rows))
        """, "{\"at\": 0, \"replies\": {\"s\": [{\"id\": \"a\"}, {\"id\": \"a\"}]}}") == ["TROUBLE FAILED two entries of the reply are called \"a\""])
    }

    @Test func `sorting puts what is not known last and the filter keeps the order`() throws {
        #expect(try shown("""
        let rows = for name, item in source("s", every: 1m) {
          let n = number(item, "n")
          give n: n, big: fallback(n, 9) > 1, view: label("{}", name)
        }
        show "bar.x" = row([views(sorted(only(rows, "big"), "n"), "view"), label("{}", highest(rows, "n"))])
        """.replacing("let rows", with: "use \"std\"\nlet rows"), "{\"at\": 0, \"replies\": {\"s\": {\"a\": {\"n\": 2}, \"b\": {}, \"c\": {\"n\": 3}, \"d\": {\"n\": 1}}}}")
            == ["row(column([c] [a] [b]) [c])"])
    }

    // MARK: Time and history

    @Test func `history takes one reading per step and none from a press or a tick`() throws {
        let simulation = try simulate("""
        let n = number(source("s", every: 10s), "n")
        let recent = history("n", n, over: 60s, every: 10s)
        let clock = now(every: 1s)
        show "bar.x" = row([label("{}", clock), button("Go", press: "go"), label("{}", choose { "p" if pressed("go"): 1 else "n": 0 })])
        show "menu.x" = chart(recent)
        """, """
        {"at": 1, "replies": {"s": {"n": 1}}}
        {"at": 4, "replies": {"s": {"n": 3}}}
        {"at": 12, "replies": {"s": {"n": 5}}}
        {"at": 14, "press": {"button": "go"}}
        {"at": 25, "failures": {"s": "timed out"}}
        {"at": 66, "replies": {"s": {"n": 7}}}
        """)
        #expect(try simulation.reading("recent", at: "25") == .known(.series([Sample(at: 4, value: 3), Sample(at: 12, value: 5)])))
        #expect(try simulation.reading("recent") == .known(.series([Sample(at: 12, value: 5), Sample(at: 66, value: 7)])))
    }

    @Test func `the managed time stands still between steps and says when it moves`() throws {
        var runtime = try Runtime(compile("show \"bar.x\" = label(\"{}\", now(every: 5s))"))
        #expect(try runtime.advance(to: Moment(at: 7))["bar.x"]?.description == "[5]")
        #expect(try runtime.advance(to: Moment(at: 9.9))["bar.x"]?.description == "[5]")
        #expect(runtime.nextTick(after: 9.9) == 10)
        #expect(runtime.nextTick(after: 10) == 15)
        #expect(throws: ProgramError.self) { try runtime.advance(to: Moment(at: 3)) }
    }

    // MARK: Presses

    @Test func `a press counts only for a button that was on screen`() throws {
        let simulation = try simulate("""
        use "std"
        let on = toggled("on", pressed("go"))
        show "bar.x" = choose { "on" if on: button("Off", press: "go") else "off": button("On", press: "go") }
        """, """
        {"at": 0, "press": {"button": "go"}}
        {"at": 1, "press": {"button": "go"}}
        {"at": 2, "press": {"button": "stop"}}
        """)
        #expect(simulation.steps.filter(\.isRecorded).map { $0.frame["bar.x"]?.description } == ["<On>", "<Off>", "<Off>"])
        #expect(simulation.steps.map(\.frame.refused) == ["no \"go\" was on screen", nil, "no \"stop\" was on screen"])
    }

    @Test func `all of a view can be a button, and one inside it is not another`() throws {
        let simulation = try simulate("""
        use "std"
        let page = chosen_or("page", "one", starts: menu_open("x"))
        show "bar.x" = label("{}", page)
        show "menu.x" = button(row([label("Two"), button("Inside", press: "inside")]), press: "page", about: "two")
        let inside = pressed("inside")
        show "notify.x" = message("inside", "", when: inside)
        """, """
        {"at": 0}
        {"at": 1, "press": {"button": "page", "about": "two"}}
        {"at": 2, "press": {"button": "inside"}}
        """)
        let frames = simulation.steps.map(\.frame)
        #expect(frames.map { $0["bar.x"]?.spoken } == ["one", "two", "two"])
        #expect(frames[0]["menu.x"]?.buttons.map(\.press) == ["page"])
        #expect(frames[0]["menu.x"]?.spoken == "Two Inside")
        #expect(frames[2].refused == "no \"inside\" was on screen")
    }

    @Test func `pick takes one entry whole, of rows and of a reply`() throws {
        #expect(try shown("""
        let s = source("s", every: 1m)
        let rows = for name, item in s { give n: number(item, "n"), name: name }
        let best = pick(highest(rows, "n"), rows)
        let same = pick(best.name, s)
        show "bar.x" = label("{} {} {}", best.name, number(same, "n"), choose { "gone" if missing(pick("c", s)): "no c" else "there": "c" })
        """, #"{"at": 0, "replies": {"s": {"a": {"n": 4}, "b": {"n": 9}}}}"#) == ["[b 9 no c]"])
    }

    @Test func `a request is only told, with what it is about`() throws {
        let lesson = try #require(Lesson.all.first { $0.title == "do something" })
        let frames = try simulate(lesson.program, lesson.recording).steps.filter(\.isRecorded).map(\.frame)
        #expect(frames.map(\.asking?.request) == [nil, Request(action: "machine.restart", arguments: ["machine": "one"]), nil])
    }

    @Test func `a button never does what another one asks for`() throws {
        #expect(problem("""
        let rows = for name, item in source("s", every: 1m) { give go: button("Restart", press: "go", asks: request("restart", machine: name)) }
        show "bar.x" = views(rows, "go")
        """)?.contains("needs about:") == true)
        let both = try simulate("""
        show "bar.x" = row([button("Start", press: "go", asks: request("start")), button("Stop", press: "go", asks: request("stop"))])
        """, """
        {"at": 0}
        {"at": 1, "press": {"button": "go"}}
        """)
        #expect(both.steps.last?.frame.asking == nil)
        #expect(both.steps.last?.frame.refused?.contains("ask for different things") == true)
    }

    @Test func `what came of a request goes with the entry it was for`() throws {
        let text = """
        let rows = for name, item in source("s", every: 1m) {
          give line: row([button("Go", press: "go", about: name, asks: request("go", it: name)), choose { "done" if known(answer("go", name)): label("done") else "not": label("not") }])
        }
        show "bar.x" = views(rows, "line")
        """
        #expect(try shown(text, """
        {"at": 0, "replies": {"s": {"a": {}}}}
        {"at": 1, "press": {"button": "go", "about": "a"}}
        {"at": 2, "results": [{"id": 1, "reply": {}}]}
        {"at": 3, "failures": {"s": "timed out"}}
        {"at": 4, "replies": {"s": {"a": {}}}}
        {"at": 5, "replies": {"s": {}}}
        {"at": 6, "replies": {"s": {"a": {}}}}
        """).map { $0.contains("[done]") } == [false, false, true, false, true, false, false])
    }

    @Test func `a program tried on what another one recorded wakes at its own times`() throws {
        let quiet = ProgramText(name: "x", text: "show \"bar.x\" = label(\"{}\", number(source(\"s\", every: 1m), \"n\"))")
        let recording = Recording(start: .init(program: quiet, state: RuntimeState()), moments: [0, 60].map { Moment(at: $0, replies: ["s": .object(["n": .number(1)])]) })
        #expect(try Simulation(quiet.compile(), recording).steps.count == 2)
        #expect(try Simulation(compile("show \"bar.x\" = label(\"{0}\", now(every: 20s))"), recording).steps.map(\.moment.at) == [0, 20, 40, 60])
    }

    @Test func `an explanation tells how old a reply is`() throws {
        let simulation = try simulate("show \"bar.x\" = label(\"{} {0}\", number(source(\"s\", every: 1m), \"n\"), now(every: 1m))", """
        {"at": 0, "replies": {"s": {"n": 1}}}
        {"at": 300}
        """)
        #expect(try simulation.graph.explain("bar.x", [], in: simulation.step(at: "end").frame).contains("replied 5m before"))
    }

    @Test func `views take a color, room and a shape of the program's own`() throws {
        let one = #"{"at": 0, "replies": {"s": {"n": 1}}}"#
        #expect(try shown("show \"bar.x\" = over([shape(\"capsule\", tone: \"#0aF1c2\"), padded(row([label(\"a\", tone: \"#2FA36B\"), label(\"b\")], gap: 0, align: \"end\"), 4)])", one)
            == ["over(capsule (#0af1c2) 4 around(row 0 apart by end([a] (#2fa36b) [b])))"])
        #expect(problem("show \"bar.x\" = label(\"a\", tone: \"#12345\")")?.contains("or a color such as") == true)
        #expect(problem("show \"bar.x\" = shape(\"star\")")?.contains("There is: circle") == true)
        #expect(problem("show \"bar.x\" = label(\"{}\", choose { \"a\" if menu_open(\"x\"): \"a\" else \"b\": \"b\" })")?.contains("nothing shows \"menu.x\"") == true)
    }

    @Test func `what bars and rings are compared with is left out while it is missing`() throws {
        let one = #"{"at": 0, "replies": {"s": {"n": 1}}}"#
        #expect(try shown("let rows = table { \"a\" give n: 1 }\nshow \"bar.x\" = row([bars(rows, \"n\", level: number(source(\"s\", every: 1m), \"usual\")), ring(20, mark: number(source(\"s\", every: 1m), \"usual\"), then: 30)])", one)
            == ["row(bars of 1 ring 20% to 30%)"])
    }

    @Test func `a timeline cuts its blocks to its times, and weighs them against one height`() throws {
        let rows = """
        let rows = table {
          "before" give start: 0, end: 10, n: 9
          "half in" give start: 50, end: 150, n: 2
          "inside" give start: 150, end: 175, n: 4
          "nothing" give start: 175, end: 180, n: 0
          "after" give start: 200, end: 300, n: 9
        }

        """
        func blocks(_ timeline: String) throws -> [View.Block] {
            let view = try #require(simulate(rows + "show \"bar.x\" = \(timeline)", #"{"at": 0}"#).steps[0].frame["bar.x"])
            guard case let .timeline(blocks, _) = view else { Issue.record("\(view)"); return [] }
            return blocks
        }
        #expect(try blocks("timeline(rows, \"n\", from: 100, to: 200)") == [.init(start: 0, end: 0.5, height: 0.5), .init(start: 0.5, end: 0.75, height: 1)])
        #expect(try blocks("timeline(rows, \"n\", from: 100, to: 200, of: 8)").map(\.height) == [0.25, 0.5])
        // Without a field something that took nothing still was there.
        #expect(try blocks("timeline(rows, from: 100, to: 200)").map(\.height) == [1, 1, 1])
        #expect(problem("let rows = table { \"a\" give n: 1 }\nshow \"bar.x\" = timeline(rows, \"n\", from: 0, to: 1)")?.contains("rows that give start: and end:") == true)
        #expect(problem(rows + "show \"bar.x\" = timeline(rows, \"n\")")?.contains("needs from: and to:") == true)
    }

    @Test func `a drawing is said by its name, and takes a tone and height`() throws {
        let frame = try simulate(#"show "bar.x" = row([drawing("M4 18L12 6L20 18Z", says: "Up", tone: "warning"), drawing("m0 0h9", size: 9, height: 20)])"#, #"{"at": 0}"#).steps[0].frame
        let view = try #require(frame["bar.x"])
        #expect(view.spoken == "Up")
        #expect(view.description == "row(drawing(Up) (warning) drawing(m0 0h9))")
        guard case let .drawing(drawing, _, _) = view.inside[1] else { Issue.record("\(view)"); return }
        #expect(drawing.size == 9 && drawing.height == 20)
    }

    @Test(arguments: ["M4.7.5-3 2e-1z", "M1,1a2 2 0 01.5.5 2 2 0 1 0 3-3", " m0 0 1 1 2 2\nZ M3 3C1 1 2 2 3 3S1 1 2 2Q1 1 2 2T3 3V1H2"])
    func `a drawing takes a path the way SVGs write it`(path: String) throws {
        #expect(try Drawing(path: path, size: 24, height: nil).path == path)
    }

    // MARK: Going on

    @Test func `going on from a checkpoint, also through a file, is the same as never stopping`() throws {
        let moments = (0 ..< 60).map { (index: Int) -> Moment in
            let (a, b) = (Double(index * 7 % 100), Double(index * 13 % 100))
            let reply = JSON.object(["a": machine(memory: a), "b": machine(memory: b)])
            return Moment(at: Double(index * 5), replies: ["machines": reply])
        }
        let graph = try machinesProgram.compile()
        let whole = try Runtime.replay(graph, moments)
        var first = Runtime(graph)
        for moment in moments[..<25] { _ = try first.advance(to: moment) }
        var file = try Recording.line(Recording.Start(program: machinesProgram, state: first.state))
        for moment in moments[25...] { try file.append(Recording.line(moment)) }
        let read = try Recording(String(decoding: file, as: UTF8.self) + "{\"at\": 9")
        let rest = try Simulation(#require(read.start).program.compile(), read)
        #expect(rest.steps.map(\.frame) == Array(whole[25...]))
    }

    @Test func `a changed program keeps what still fits and says what it forgets`() throws {
        var runtime = try Runtime(compile(peaks.replacing("count(rows)", with: "most(rows, \"peak\")")))
        _ = try runtime.advance(to: Moment(at: 0, replies: ["s": .object(["a": .object(["used": .number(9)])])]))
        let renamed = try compile(peaks.replacing("count(rows)", with: "most(rows, \"peak\")").replacing("{}\"", with: "peak {}\""))
        #expect(Runtime(renamed, from: runtime.state).state.slots["peak"] == [["a"]: .number(9)])
        #expect(Runtime.forgotten(from: runtime.state, by: renamed).isEmpty)
        let other = try compile("show \"bar.x\" = label(\"a\")")
        #expect(Runtime.forgotten(from: runtime.state, by: other) == ["peak"])
    }
}
