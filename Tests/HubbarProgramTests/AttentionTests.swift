import Testing
@testable import HubbarProgram

/// `attention` of the standard library: who is shown, and for how long.
struct AttentionTests {
    /// Shows the entries of a source in turns.
    private func turns(hold: String, gain: Int = 1) throws -> Graph {
        try compile("""
        use "std"
        let rows = for name, item in source("s", every: 1h) { give score: number(item, "n"), pin: button("Pin", press: "pin", about: name) }
        let pin = choose { "pressed" if pressed("pin"): about("pin") else "as it was": previous("pin", starting: "") }
        keep "pin" = pin
        show "bar.x" = label("{}", attention("bar", rows, hold: \(hold), gain: \(gain), pin: pin))
        show "menu.x" = views(rows, "pin")
        """)
    }

    private func reply(_ at: Double, _ scores: [String: Double]) -> Moment {
        Moment(at: at, replies: ["s": .object(scores.mapValues { .object(["n": .number($0)]) })])
    }

    /// When another one came on, woken for the time as the app does, until `end`.
    private func changes(_ graph: Graph, _ moments: [Moment], until end: Double) throws -> [String] {
        var before = ""
        return try Simulation(graph, Recording(moments: moments + [Moment(at: end)])).steps.compactMap { step in
            let shown = step.frame["bar.x"]?.description ?? "none"
            defer { before = shown }
            return shown == before ? nil : "\(plain(step.moment.at)) \(shown)"
        }
    }

    @Test func `a program that only takes turns is worked out again every five seconds`() throws {
        var runtime = try Runtime(turns(hold: "10s"))
        _ = try runtime.advance(to: reply(100, ["a": 1, "b": 1]))
        #expect(runtime.nextTick(after: 100) == 105)
    }

    @Test func `a hold that ends between two steps lasts until the next`() throws {
        // c comes at 20, on a step, and leads by too little to keep its place.
        let moments = [reply(0, ["a": 50]), reply(20, ["a": 50, "c": 51])]
        #expect(try changes(turns(hold: "12s"), moments, until: 60) == ["0 [a]", "20 [c]", "35 [a]", "50 [c]"])
    }

    @Test(arguments: [("10s", "25"), ("12s", "30")])
    func `one that comes on between two steps still gets its whole hold`(hold: String, end: String) throws {
        // a leaves at 14, just before a step, and b takes its place.
        let moments = [reply(0, ["a": 50, "b": 1]), reply(14, ["b": 1, "c": 1])]
        #expect(try changes(turns(hold: hold), moments, until: 31) == ["0 [a]", "14 [b]", "\(end) [c]"])
    }

    @Test func `a pin shows at once, also between two steps and within a hold`() throws {
        let moments = [reply(0, ["a": 50, "b": 1]), Moment(at: 6.5, press: .init("pin", about: "b"))]
        #expect(try changes(turns(hold: "30s"), moments, until: 60) == ["0 [a]", "6.5 [b]"])
    }
}
