import Testing
@testable import HubbarProgram

struct LanguageTests {
    @Test(arguments: [
        ("let a = 1", "nothing is shown"),
        ("show \"bar.x\" = 3", "expected a view"),
        ("show \"widget.x\" = label(\"a\")", "there is no place"),
        ("show \"bar.x\" = label(\"a\")\nshow \"menu.y\" = label(\"a\")", "can't be opened without \"bar.y\""),
        ("show \"bar.x\" = label(\"{}\")", "1 holes"),
        ("show \"bar.x\" = labl(\"a\")", "there is no \"labl\""),
        ("show \"bar.x\" = label(\"a\", tone: \"loud\")", "no tone \"loud\""),
        ("show \"bar.x\" = drawing(\"L1 1\")", "starts with M"),
        ("show \"bar.x\" = drawing(\"M1 1\\\"/><script\")", "stops making sense at character 5"),
        ("show \"bar.x\" = drawing(\"M1 1C2 2\")", "number 3 of the 6 that C takes goes: it ends there"),
        ("show \"bar.x\" = drawing(\"M1 1 9B\")", "number 2 of the 2 that M takes goes"),
        ("show \"bar.x\" = label(\"a\", colour: \"red\")", "takes no colour:"),
        ("let a = previous(\"s\", starting: 0)\nshow \"bar.x\" = label(\"{}\", a)", "read and never kept"),
        ("keep \"s\" = 1\nshow \"bar.x\" = label(\"a\")", "kept and never read"),
        ("show \"bar.x\" = button(\"Go\", press: \"go\")", "does nothing"),
        ("let p = pressed(\"go\")\nshow \"bar.x\" = choose { \"a\" if p: label(\"a\") else \"b\": label(\"b\") }", "nothing shows a button"),
        ("func f(x) { f(x) }\nshow \"bar.x\" = f(1)", "nothing can call itself"),
        ("let a = \"x\" + 1", "can't work out text + number"),
        ("show \"bar.x\" = label(\"never closes)", "never closes"),
        ("let a = now(every: 0s)", "1 second or longer"),
        ("let a = history(\"a\", now(every: 1s), over: 10d, every: 1s)", "at most 1000 readings"),
        ("let r = for n, i in source(\"a\", every: 1m) { let u = number(i, \"u\") give u: u }\nshow \"bar.x\" = label(\"{}\", u)", "nothing is called \"u\""),
    ])
    func `a program that can't work says why`(text: String, expected: String) throws {
        let found = try #require(problem(text))
        #expect(found.contains(expected), "\(found)")
    }

    @Test func `a problem points at its line, and names who used the function it is in`() throws {
        let found = try #require(problem("""
        func half(x) {
          x / 2
        }
        show "bar.x" = label("{}", half("a"))
        """))
        #expect(found.contains("test.hub:2:5"))
        #expect(found.contains("in half, used at test.hub:4:"))
    }

    @Test func `functions that call functions can't grow without end`() throws {
        let doubling = (1 ... 40).map { "func f\($0)(x) { f\($0 - 1)(x) + f\($0 - 1)(x) }" }.joined(separator: "\n")
        let found = try #require(problem("func f0(x) { x }\n\(doubling)\nshow \"bar.x\" = label(\"{}\", f40(now(every: 1s)))"))
        #expect(found.contains("steps to build"))
    }

    @Test func `nesting without end is refused, not a crash`() throws {
        let calls = (1 ... 400).map { "func f\($0)(x) { f\($0 - 1)(x) }" }.joined(separator: "\n")
        #expect(problem("func f0(x) { x }\n\(calls)\nlet a = f400(1)")?.contains("nested more than") == true)
        #expect(problem("let a = " + String(repeating: "(", count: 5000))?.contains("nested more than") == true)
    }

    @Test func `names, spaces and comments do not change what a program is`() throws {
        let one = try compile("let a = source(\"s\", every: 1m)\nshow \"bar.x\" = label(\"{}\", number(a, \"n\"))")
        let other = try compile("// the same\nlet reply = source( \"s\", every: 60s )\nlet n = number(reply, \"n\")\nshow \"bar.x\" = label(\"{}\", n)")
        #expect(one.fingerprint == other.fingerprint)
        #expect(try compile("let a = source(\"s\", every: 1m)\nshow \"bar.x\" = label(\"{}\", number(a, \"m\"))").fingerprint != one.fingerprint)
    }

    @Test(arguments: Lesson.all.map(\.title))
    func `every lesson builds and shows no trouble it does not teach`(title: String) throws {
        let lesson = try #require(Lesson.all.first { $0.title == title })
        let simulation = try simulate(lesson.program, lesson.recording)
        for step in simulation.steps {
            for surface in simulation.graph.surfaces where !surface.hasPrefix(Surface.notify) {
                let shown = try #require(step.frame[surface]).description
                #expect(!shown.contains("TROUBLE") || title == "a list that changes" || step.moment.at == 0, "\(shown)")
            }
        }
    }

    @Test func `the summary tells what it asks for before it runs`() throws {
        let graph = try machinesProgram.compile()
        #expect(graph.sources == ["machines": 10])
        #expect(graph.items == ["machines"])
        #expect(graph.actions.isEmpty)
    }
}
