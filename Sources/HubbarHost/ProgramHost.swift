import Foundation
import HubbarProgram
import Observation

/// Runs every program in the store, and follows the files: a changed program takes over from the one
/// that runs with what it remembers, and one that can't be built leaves that one running.
@MainActor
@Observable
public final class ProgramHost {
    public private(set) var runners: [String: ProgramRunner] = [:]
    /// What is wrong with a program's file, by program.
    public private(set) var problems: [String: String] = [:]
    /// The studio's items that a program stands in for, with its name. Only one that runs does, so a broken program
    /// never leaves the person with nothing.
    public private(set) var replaced: [String: String] = [:]

    @ObservationIgnored private let store: ProgramStore
    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private let outside: Outside
    /// The text of each that was last tried, with why it did not build.
    @ObservationIgnored private var stamp: [String: Date]?
    @ObservationIgnored private var seen: [String: (program: ProgramText, problem: String?)] = [:]
    @ObservationIgnored private var recorders: [String: Recorder] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var syncing: Task<Void, Never>?

    public init(store: ProgramStore = ProgramStore(), clock: @escaping @Sendable () -> Date = { Date() }, outside: Outside) {
        self.store = store
        self.clock = clock
        self.outside = outside
    }

    /// Looks at the files every two seconds, which also notices an edit through a link or in place.
    public func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await sync()
                for runner in runners.values { runner.start() }
                try? await Task.sleep(for: .seconds(2), tolerance: .seconds(1))
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        for runner in runners.values { runner.stop() }
    }

    /// Looks at the files now, for a change made from hubbar's own window.
    public func look() { Task { await sync() } }

    /// One look at a time: two at once could both start the same program.
    func sync() async {
        let task = Task { [before = syncing] in
            await before?.value
            await follow()
        }
        syncing = task
        await task.value
    }

    private func follow() async {
        defer { standIn() }
        // Taken before reading, so what changes in the meantime is seen the next time.
        let now = store.stamp()
        guard now != stamp else { return }
        stamp = now
        let names = store.names()
        for gone in Set(seen.keys).union(problems.keys).subtracting(names) {
            runners.removeValue(forKey: gone)?.stop()
            problems[gone] = nil
            (seen[gone], recorders[gone]) = (nil, nil)
        }
        for name in names {
            do {
                let program = try store.program(name)
                if seen[name]?.program != program { seen[name] = (program, await start(program)) }
                tell(seen[name]?.problem, of: name)
            } catch { tell(String(describing: error), of: name) }
        }
    }

    /// Puts a program in place of the one that runs under its name, going on from what that held.
    /// Gives why it can't, and then that one is left running.
    private func start(_ program: ProgramText) async -> String? {
        let name = program.name
        do {
            _ = try program.compile()
            let recorder = recorders[name] ?? store.recorder(name)
            recorders[name] = recorder
            let state = if let running = runners[name] { running.runtime.state } else { await Task.detached { recorder.resume() }.value }
            let open = runners[name]?.open ?? []
            runners[name]?.stop()
            runners[name] = try ProgramRunner(program, from: state, recorder: recorder, clock: clock, open: open, outside: outside)
            return nil
        } catch { return String(describing: error) }
    }

    private func tell(_ problem: String?, of name: String) { if problems[name] != problem { problems[name] = problem } }

    private func standIn() {
        // One that can't be read changes nothing: the move command says what is wrong with it.
        guard let instead = try? store.instead() else { return }
        let now = instead.filter { runners[$0.value].map { $0.problem == nil && !$0.graph.items.isEmpty } == true }
        if replaced != now { replaced = now }
    }
}
