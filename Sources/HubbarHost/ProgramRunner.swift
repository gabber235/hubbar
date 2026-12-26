import Foundation
import HubbarProgram
import Observation

/// One program, live: asks its connections at the pace it wants, wakes it when its time moves,
/// hands it presses, has done what they ask for once that is allowed, and writes all of it down.
/// What it shows is `surfaces`, which changes only when something looks different.
@MainActor
@Observable
public final class ProgramRunner {
    public let program: ProgramText
    public let graph: Graph
    public private(set) var surfaces: [String: HubbarProgram.View] = [:]
    /// All of what it held at the last moment, for whoever looks into it.
    public private(set) var frame: Frame?
    /// Why the program stands still, when that is so.
    public private(set) var problem: String?
    /// Why it is not recorded, though it runs.
    public private(set) var unrecorded: String?
    /// What the person has to say yes or no to before it is done, the first asked first.
    public private(set) var questions: [Question] = []

    public struct Question: Hashable, Sendable {
        public let words: String
        let asking: Frame.Asking
    }

    @ObservationIgnored private(set) var runtime: Runtime
    @ObservationIgnored private let outside: Outside
    @ObservationIgnored private let recorder: Recorder?
    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private let zone: @Sendable () -> String
    @ObservationIgnored private var asked: [String: Double] = [:]
    @ObservationIgnored private var asking: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var doing: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var isStopped = false
    /// The items whose menu is open.
    @ObservationIgnored private(set) var open: Set<String>

    public init(
        _ program: ProgramText, from state: RuntimeState = RuntimeState(), recorder: Recorder? = nil, clock: @escaping @Sendable () -> Date = { Date() },
        zone: @escaping @Sendable () -> String = { TimeZone.autoupdatingCurrent.identifier }, open: Set<String> = [], outside: Outside
    ) throws {
        self.program = program
        graph = try program.compile()
        runtime = Runtime(graph, from: state)
        self.recorder = recorder
        self.clock = clock
        self.zone = zone
        self.open = open
        self.outside = outside
        // Nobody is left to hear what came of these, and a second try is the person's to make.
        deliver(results: runtime.state.waiting.map { .init(id: $0, problem: "the program started again before an answer came") })
    }

    /// One that can only read.
    public convenience init(_ program: ProgramText, from state: RuntimeState = RuntimeState(), recorder: Recorder? = nil, clock: @escaping @Sendable () -> Date = { Date() }, read: @escaping @Sendable (String) async -> Reply) throws {
        try self.init(program, from: state, recorder: recorder, clock: clock, outside: Outside(read: { source, _ in await read(source) }))
    }

    public func start() {
        guard loop == nil, !isStopped else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.step() else { return }
                try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(100))
            }
        }
    }

    /// Ends it for good. Another program may go on from here, so nothing that still comes in counts.
    public func stop() {
        isStopped = true
        loop?.cancel()
        loop = nil
        for task in asking.values { task.cancel() }
        asking = [:]
        // What was sent can't be called back, so it is left to finish.
        do { try recorder?.flush() } catch { unrecorded = error.localizedDescription }
    }

    // MARK: What the person does

    public func press(_ button: HubbarProgram.View.Button) {
        deliver(press: Moment.Press(button.press, about: button.about))
    }

    /// The menu under an item opened or closed. Only a program that looks at that gets to know.
    public func menu(_ item: String, isOpen: Bool) {
        if isOpen { open.insert(item) } else { open.remove(item) }
        if watched != runtime.state.open ?? [] { deliver() }
    }

    private var watched: Set<String> { open.intersection(graph.watched) }

    /// Yes or no to the first question.
    public func answer(_ isYes: Bool) {
        guard !questions.isEmpty else { return }
        let question = questions.removeFirst()
        if isYes { carryOut(question.asking) } else { deliver(results: [.init(id: question.asking.id)]) }
    }

    /// No to every question, for when the menu that asks them closes.
    public func declineAll() { while !questions.isEmpty { answer(false) } }

    /// Reads everything again now, also what is not due yet.
    public func refresh() { for source in graph.sources.keys { ask(source, clock().timeIntervalSince1970, atMost: 0) } }

    private func handle(_ asked: Frame.Asking) {
        // The program's own sources are its own to read again.
        if asked.request.action == "refresh" {
            refresh()
            return deliver(results: [.init(id: asked.id, reply: .flag(true))])
        }
        doing[asked.id] = Task { [weak self, outside, name = program.name] in
            let permit = await outside.permit(name, asked.request)
            guard let self else { return }
            doing[asked.id] = nil
            switch permit {
            case .allowed: carryOut(asked)
            case let .ask(words): questions.append(Question(words: words, asking: asked))
            case let .refused(words): deliver(results: [.init(id: asked.id, problem: words)])
            }
        }
    }

    private func carryOut(_ asked: Frame.Asking) {
        doing[asked.id] = Task { [weak self, outside, name = program.name] in
            let reply = await outside.carryOut(name, asked.request)
            guard let self else { return }
            doing[asked.id] = nil
            switch reply {
            case let .reply(json): deliver(results: [.init(id: asked.id, reply: json)])
            case let .failure(words): deliver(results: [.init(id: asked.id, problem: words)])
            }
        }
    }

    // MARK: Time passing

    /// Does what is due now, and gives how many seconds from now something is next.
    func step() -> Double {
        let now = clock().timeIntervalSince1970
        var next = now + 3600
        for (source, every) in graph.sources {
            // Also when the clock was set back, which would otherwise keep it waiting.
            let due = asked[source].flatMap { $0 > now ? nil : $0 + every } ?? now
            if due <= now { ask(source, now, atMost: every / 2) }
            next = min(next, max(due, now) <= now ? now + every : due)
        }
        if let last = runtime.state.at, let tick = runtime.nextTick(after: last) {
            if tick <= now { deliver() }
            next = min(next, runtime.nextTick(after: max(now, last)) ?? next)
        }
        return max(next - now, 0.05)
    }

    private func ask(_ source: String, _ now: Double, atMost age: Double) {
        guard asking[source] == nil else { return }
        asked[source] = now
        asking[source] = Task { [weak self, outside] in
            let reply = await outside.read(source, age)
            guard !Task.isCancelled, let self else { return }
            asking[source] = nil
            switch reply {
            case let .reply(json): deliver(replies: [source: json])
            case let .failure(words): deliver(failures: [source: words])
            }
        }
    }

    /// Waits until everything asked for has answered.
    func settle() async { while let task = asking.values.first ?? doing.values.first { await task.value } }

    private func deliver(replies: [String: JSON] = [:], failures: [String: String] = [:], press: Moment.Press? = nil, results: [Moment.Result] = []) {
        guard !isStopped else { return }
        let zone = zone()
        // The clock can be set back; a program's time only stands still then.
        let moment = Moment(at: max(clock().timeIntervalSince1970, runtime.state.at ?? 0), replies: replies, failures: failures, press: press, results: results, zone: zone == runtime.state.zone ? nil : zone, open: watched == runtime.state.open ?? [] ? nil : watched)
        let before = runtime.state
        let frame: Frame
        do {
            frame = try runtime.advance(to: moment)
            self.frame = frame
            if problem != nil { problem = nil }
            let shown = Dictionary(uniqueKeysWithValues: graph.surfaces.compactMap { name in frame[name].map { (name, $0) } })
            if shown != surfaces { surfaces = shown }
        } catch {
            problem = String(describing: error)
            return
        }
        let isTick = replies.isEmpty && failures.isEmpty && press == nil && results.isEmpty && moment.open == nil && frame.notices.isEmpty
        record(moment, after: before, now: !isTick)
        for notice in frame.notices { outside.tell(program.name, notice) }
        if let asked = frame.asking { handle(asked) }
    }

    private func record(_ moment: Moment, after state: RuntimeState, now: Bool) {
        guard let recorder else { return }
        var words: String?
        do { try recorder.add(moment.shortened(after: state), of: program, after: state, now: now) } catch { words = "this is not being recorded: \(error.localizedDescription)" }
        if unrecorded != words { unrecorded = words }
    }
}
