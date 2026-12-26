import Testing
@testable import HubbarProgram

/// The machines program that comes with hubbar, which uses nothing but the public language.
struct MachinesProgramTests {
    private func run(_ moments: [Moment]) throws -> Simulation { try Simulation(machinesProgram.compile(), Recording(moments: moments)) }

    private func readings(_ at: Double, _ machines: [String: JSON]) -> Moment { Moment(at: at, replies: ["machines": .object(machines)]) }

    private func shown(_ simulation: Simulation, at time: Double) throws -> String {
        guard case let .known(.text(name)) = try simulation.reading("shown", at: "\(time)") else { return "nobody" }
        return name
    }

    @Test func `the machines take turns, and the one that is nearly full comes up most`() throws {
        let calm = (0 ... 60).map { readings(Double($0 * 10), ["Atlas": machine(memory: 40), "Forge": machine(memory: 40)]) }
        let busy = (0 ... 60).map { readings(Double($0 * 10), ["Atlas": machine(memory: 40), "Forge": machine(memory: 95)]) }
        func turns(_ moments: [Moment]) throws -> [String: Int] {
            let simulation = try run(moments), shown = try simulation.graph.find("shown")
            return simulation.steps.reduce(into: [:]) { counts, step in
                if case let .known(.text(name)) = step.frame[shown] { counts[name, default: 0] += 1 }
            }
        }
        let even = try turns(calm), uneven = try turns(busy)
        #expect(abs((even["Forge"] ?? 0) - (even["Atlas"] ?? 0)) < 40, "\(even)")
        #expect((uneven["Forge"] ?? 0) > 2 * (uneven["Atlas"] ?? 0), "\(uneven)")
        #expect((uneven["Atlas"] ?? 0) > 0, "\(uneven)")
    }

    @Test func `a third machine joins and one leaves, and the menu follows`() throws {
        let simulation = try run([
            readings(0, ["Atlas": machine(memory: 40), "Forge": machine(memory: 50)]),
            readings(10, ["Atlas": machine(memory: 40), "Forge": machine(memory: 50), "Studio": machine(memory: 99)]),
            readings(30, ["Studio": machine(memory: 30)]),
        ])
        func cards(_ step: String) throws -> Int {
            guard case let .stack(.columns, cards, _, _)? = try simulation.step(at: step).frame["menu.machines"] else { return 0 }
            return cards.count
        }
        #expect(try [cards("0"), cards("10"), cards("end")] == [2, 3, 1])
        #expect(try shown(simulation, at: 30) == "Studio")
    }

    @Test func `one machine that does not answer leaves the other as it is`() throws {
        let simulation = try run([readings(0, ["Atlas": machine(memory: 40), "Forge": .failed("timed out")])])
        #expect(try shown(simulation, at: 0) == "Atlas")
        let menu = try #require(simulation.steps[0].frame["menu.machines"]).description
        #expect(menu.contains("Forge: timed out"))
        #expect(menu.contains("[40%]"))
    }

    @Test func `a pin holds against a higher score, and waiting starts only once it is released`() throws {
        var moments = [readings(0, ["Atlas": machine(memory: 40), "Forge": machine(memory: 95)])]
        moments.append(Moment(at: 2, press: .init("pin", about: "Atlas")))
        moments += (1 ... 5).map { readings(Double($0 * 10), ["Atlas": machine(memory: 40), "Forge": machine(memory: 95)]) }
        moments.append(Moment(at: 55, press: .init("unpin", about: "Atlas")))
        moments.append(Moment(at: 70))
        let simulation = try run(moments)
        #expect(try shown(simulation, at: 50) == "Atlas")
        #expect(try simulation.graph.explain("bar.machines", in: simulation.step(at: "50").frame).contains("TOOK \"pinned\""))
        // While pinned it was on screen, so it has waited for nothing.
        #expect(try simulation.reading("waited", "Atlas", at: "55") == .known(.number(0)))
        #expect(try simulation.reading("waited", "Atlas", at: "56") == .known(.number(1)))
        #expect(try shown(simulation, at: 57) == "Forge")
    }

    /// The same readings, with details unfolded and folded, stray presses and extra ticks strewn in.
    @Test(arguments: 0 ..< 12)
    func `looking closer never changes which machine is shown`(seed: Int) throws {
        var random = Numbers(seed: UInt64(seed))
        let names = ["Atlas", "Forge", "Studio"]
        let plain = (0 ..< 40).map { step -> Moment in
            let present = names.filter { _ in Double.random(in: 0 ... 1, using: &random) > 0.1 }
            return readings(Double(step * 10), Dictionary(uniqueKeysWithValues: present.map { ($0, machine(memory: Double(Int.random(in: 20 ... 99, using: &random)))) }))
        }
        let busy = plain.flatMap { moment -> [Moment] in
            let times = (0 ..< 3).map { _ in moment.at + Double.random(in: 0.01 ... 9.9, using: &random) }.sorted()
            return [moment] + times.map { Bool.random(using: &random) ? Moment(at: $0) : Moment(at: $0, press: .init("details", about: names.randomElement(using: &random))) }
        }
        let (one, other) = try (run(plain), run(busy))
        for second in stride(from: 0.0, through: 390, by: 1) {
            #expect(try one.reading("shown", at: "\(second)") == other.reading("shown", at: "\(second)"))
        }
    }

    private struct Numbers: RandomNumberGenerator {
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
