import Foundation
import HubbarCore
import Testing
@testable import HubbarHost
@testable import HubbarProgram

@MainActor
struct OwnSourcesTests {
    private let now = Date(timeIntervalSince1970: 1_796_472_000)

    private var snapshot: MachineSnapshot { MachineSnapshot(hostname: "forge", observedAt: now, cpuPercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2) }

    private func run(_ id: String, _ title: String) -> WorkRun {
        WorkRun(id: id, thread: id, piece: id, title: title, provider: .claude, start: now - 600, end: nil)
    }

    private func sources(_ machines: [MachineState]) throws -> OwnSources {
        var readings = HubbarEngine.Readings.empty
        readings.machines = machines
        let store = try HistoryStore(file: nil), now = OwnSources.Now(at: now, readings: readings)
        return OwnSources(threads: T3Threads(file: URL(filePath: "/nowhere/t3.sqlite")), now: { now }, history: { store })
    }

    @Test func `work tells what runs on every machine, once, and where`() async throws {
        let work = try await sources([
            MachineState(id: "1", name: "forge", snapshot: snapshot, runs: [run("a", "Offline mode"), run("b", "Faster start")]),
            // The same machine connected twice.
            MachineState(id: "2", name: "vault", snapshot: snapshot, runs: [run("b", "Faster start")]),
        ]).read("work")
        guard case let .object(fields) = work, case let .list(running)? = fields["running"] else { Issue.record("no list of what runs"); return }
        let told = running.map { one -> String in
            guard case let .object(fields) = one, case let .text(title)? = fields["title"], case let .text(machine)? = fields["machine"] else { return "?" }
            return "\(title) on \(machine)"
        }
        #expect(told.sorted() == ["Faster start on forge", "Offline mode on forge"])
    }

    @Test func `work says so when nothing keeps threads`() async throws {
        let sources = try sources([])
        await #expect(throws: ConnectionProblem.self) { _ = try await sources.read("work") }
    }
}
