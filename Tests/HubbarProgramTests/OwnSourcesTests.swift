import Foundation
import HubbarCore
import Synchronization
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

    @Test func `a piece waits only when nothing works on it, and tells what its helper waits for`() async throws {
        func wait(_ thread: String, of piece: String, _ cause: WaitingThread.Cause, _ about: String? = nil) -> WaitingThread {
            WaitingThread(thread: thread, piece: piece, title: piece, provider: .claude, cause: cause, about: about, since: now - 60)
        }
        let waits = [wait("a", of: "a", .helper), wait("b", of: "b", .helper), wait("c", of: "b", .checks, "studio/atlas#41"), wait("d", of: "d", .helper)]
        let work = try await sources([MachineState(id: "1", name: "forge", snapshot: snapshot, runs: [run("a", "Offline mode")], waiting: waits)]).read("work")
        guard case let .object(fields) = work, case let .list(waiting)? = fields["waiting"] else { Issue.record("no list of what waits"); return }
        #expect(Set(waiting) == [
            .object(["piece": .text("b"), "title": .text("b"), "machine": .text("forge"), "provider": .text("Claude"), "for": .text("checks"), "about": .text("atlas#41"), "since": .number(1_796_471_940)]),
            .object(["piece": .text("d"), "title": .text("d"), "machine": .text("forge"), "provider": .text("Claude"), "for": .text("helper"), "since": .number(1_796_471_940)]),
        ])
    }

    @Test func `a machine's past tells its gpu only when it was told`() async throws {
        func sample(_ seconds: Double, gpu: Double?) -> MachineSample {
            MachineSample(observedAt: now + seconds, cpuPercent: 20, memoryUsedBytes: 1, memoryTotalBytes: 2, gpuPercent: gpu)
        }
        // The first step is from before its agent could tell, the second from while it was updated.
        let history = [sample(0, gpu: nil), sample(300, gpu: nil), sample(310, gpu: 40), sample(320, gpu: 60)]
        let past = try await sources([MachineState(id: "1", name: "forge", snapshot: snapshot, history: history)]).read("machine-history")
        #expect(past == .object(["forge": .list([
            .object(["at": .number(1_796_472_000), "cpu": .number(20), "memory": .number(50)]),
            .object(["at": .number(1_796_472_300), "cpu": .number(20), "memory": .number(50), "gpu": .number(50)]),
        ])]))
    }

    @Test func `work says so when nothing keeps threads`() async throws {
        let sources = try sources([])
        await #expect(throws: ConnectionProblem.self) { _ = try await sources.read("work") }
    }

    @Test func `programs that read at about the same time share what was worked out`() async throws {
        let asked = Mutex(0), time = Mutex(now), now = OwnSources.Now(at: now, readings: .empty), nowhere = URL(filePath: "/nowhere/hubbar.json")
        let connections = Connections(config: ConfigStore(file: nowhere), own: OwnSources(now: { asked.withLock { $0 += 1 }; return now }, history: { nil }), clock: { time.withLock { $0 } })
        _ = await connections.read("budgets", atMost: 30)
        time.withLock { $0 += 29 }
        _ = await connections.read("budgets", atMost: 30)
        #expect(asked.withLock { $0 } == 1)
        // Who wants it as it is now gets that, and so does who comes too late.
        _ = await connections.read("budgets")
        #expect(asked.withLock { $0 } == 2)
        time.withLock { $0 += 31 }
        _ = await connections.read("budgets", atMost: 30)
        #expect(asked.withLock { $0 } == 3)
    }
}
