import Testing
@testable import HubbarProgram

/// What the words of a program stand for, so a person can read it from value to value.
struct CodeTests {
    private let text = """
    func share(part, whole = 100) {
      let ratio = part / whole
      ratio * 100
    }
    let machines = table { "Big" give cpu: 90 "Small" give cpu: 10 }
    let busy = for name, machine in machines { give load: share(machine.cpu) }
    let top = pick("Small", busy, "load")
    let tone = choose { "too busy" if top > 80: "warning" else "calm": "quiet" }
    show "bar.x" = label("{}", top, tone: tone)
    """

    private func ran() throws -> (graph: Graph, frame: Frame) {
        let simulation = try simulate(text, #"{"at": 0}"#)
        return (simulation.graph, try simulation.step(at: "end").frame)
    }

    private func mark(_ graph: Graph, line: Int, _ name: String, _ kind: CodeMark.Kind = .used) throws -> CodeMark {
        try #require(graph.code.first { $0.place.line == line && $0.name == name && $0.kind == kind })
    }

    @Test("a name holds a value, and leads to where it got that") func names() throws {
        let (graph, frame) = try ran()
        let top = try mark(graph, line: 8, "top")
        #expect(graph.readings(of: top, in: frame).map(\.reading) == [.known(.number(10))])
        #expect(top.definition?.description == "test.hub:7:5")
        #expect(top.place.length == 3)
    }

    @Test("a field leads to where a for gives it, after a dot and in quotes") func fields() throws {
        let (graph, frame) = try ran()
        #expect(try mark(graph, line: 7, "load").definition?.description == "test.hub:6:49")
        let cpu = try mark(graph, line: 6, "cpu")
        #expect(cpu.definition?.line == 5)
        #expect(graph.readings(of: cpu, in: frame).map(\.path) == [["Big"], ["Small"]])
    }

    @Test("inside a function, words stand for what this use of it handed over") func functions() throws {
        let (graph, frame) = try ran()
        let used = try mark(graph, line: 6, "share", .function)
        #expect(used.definition?.description == "test.hub:1:6")
        let inside = graph.marks(in: "test.hub", from: [used.place])
        let part = try #require(inside.first { $0.name == "part" && $0.kind == .used })
        #expect(part.definition?.line == 1)
        #expect(part.given?.line == 6)
        #expect(graph.readings(of: part, in: frame).map(\.reading) == [.known(.number(90)), .known(.number(10))])
        #expect(!graph.marks(in: "test.hub").contains { $0.name == "ratio" })
    }

    @Test("a choice knows which case it took, and where each is written") func choices() throws {
        let (graph, frame) = try ran()
        let choice = try #require(graph.code.first { $0.name == "choose" })
        guard case let .choice(cases) = choice.kind else { return }
        #expect(cases.map(\.name) == ["too busy", "calm"])
        #expect(cases[0].start.column == 21)
        #expect(graph.taken(choice, in: frame) == 1)
    }

    @Test("a value leads back to its name") func written() throws {
        let (graph, _) = try ran()
        #expect(try graph.written(graph.find("tone"))?.place.line == 8)
    }

    @Test("every example's words are where the code says") func examples() throws {
        for (name, text) in Library.examples {
            let program = ProgramText(name: name, text: text)
            for mark in try program.compile().code {
                let lines = try #require(program.source(of: mark.place.file)).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                let word = lines[mark.place.line - 1].dropFirst(mark.place.column - 1).prefix(mark.place.length)
                #expect(word == mark.name || word == "\"\(mark.name)\"" || word.allSatisfy { !$0.isLetter } || mark.name == "not", "\(mark.place) is \(word), not \(mark.name)")
            }
        }
    }
}
