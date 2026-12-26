/// A program over a recording: every moment with what it held.
public struct Simulation: Sendable {
    public struct Step: Sendable {
        public let moment: Moment
        public let frame: Frame
        /// Whether the recording has this moment, or the program woke itself for the time.
        public let isRecorded: Bool
    }

    /// More would mean a recording far too long for how often the program looks at the time.
    static let mostTicks = 100_000

    public let graph: Graph
    public let steps: [Step]
    /// What the program holds at the end, to go on from.
    public let end: RuntimeState

    /// A longer time without anything is one hubbar did not run in, so nothing woke in it either.
    static let longestQuiet = 3600.0

    /// Runs `graph` as the app would. The app writes ticks down, so a recording it made of this very
    /// program has them. One written by hand has none, and one of another program has the ticks that
    /// one woke for, so there this gets a tick each time the app would have woken it.
    public init(_ graph: Graph, _ recording: Recording) throws {
        var runtime = Runtime(graph, from: recording.start?.state ?? RuntimeState())
        var steps: [Step] = [], ticks = 0
        let isWhole = !recording.programs.isEmpty && Set(recording.programs).allSatisfy { (try? $0.compile().fingerprint) == graph.fingerprint }
        for moment in recording.moments {
            while !isWhole, let last = steps.last, let tick = runtime.nextTick(after: last.moment.at), tick < moment.at, recording.start == nil || moment.at - last.moment.at <= Self.longestQuiet {
                ticks += 1
                guard ticks <= Self.mostTicks else { throw ProgramError("this recording needs more than \(Self.mostTicks) ticks of the program's now(every:). Make it shorter, or the steps longer") }
                let quiet = Moment(at: tick)
                steps.append(Step(moment: quiet, frame: try runtime.advance(to: quiet), isRecorded: false))
            }
            steps.append(Step(moment: moment, frame: try runtime.advance(to: moment), isRecorded: true))
        }
        guard !steps.isEmpty else { throw ProgramError("the recording holds no moments") }
        self.graph = graph
        self.steps = steps
        end = runtime.state
    }

    /// What the program held at the end of a recording the app made, without keeping what came before.
    public static func end(of recording: Recording, _ graph: Graph) throws -> RuntimeState {
        var runtime = Runtime(graph, from: recording.start?.state ?? RuntimeState())
        for moment in recording.moments { _ = try runtime.advance(to: moment) }
        return runtime.state
    }

    /// The last `most` steps at which something could be seen to change, for looking back through a
    /// long recording without holding a frame for every tick of it. Goes through what one program did.
    static func recent(_ graph: Graph, _ recording: Recording, most: Int) throws -> [Step] {
        var runtime = Runtime(graph, from: recording.start?.state ?? RuntimeState())
        var steps: [Step] = [], before: [Reading] = []
        for moment in recording.moments {
            let frame = try runtime.advance(to: moment)
            let shown = graph.surfaces.compactMap { graph.outputs[$0] }.map { frame[$0] }
            defer { before = shown }
            guard shown != before || moment.press != nil || frame.refused != nil else { continue }
            steps.append(Step(moment: moment, frame: frame, isRecorded: true))
            // Dropped in batches, since each one moves all the others.
            if steps.count >= 2 * most { steps.removeFirst(steps.count - most) }
        }
        return steps.suffix(most)
    }

    /// A step of the past, with the program that took it: another one may run by now.
    public struct Past: Sendable {
        public let step: Step
        public let program: ProgramText
        public let graph: Graph
    }

    /// The last `most` steps of all that is recorded, each as the program of that time worked it out.
    public static func past(_ history: [Recording], most: Int) throws -> [Past] {
        var found: [Past] = [], known: (program: ProgramText, graph: Graph)?
        for recording in history.reversed() where found.count < most {
            guard let program = recording.start?.program else { continue }
            let graph = if let known, known.program == program { known.graph } else { try program.compile() }
            known = (program, graph)
            found = try recent(graph, recording, most: most - found.count).map { Past(step: $0, program: program, graph: graph) } + found
        }
        return found
    }

    /// The steps worth telling: what was recorded, and every tick at which something on a surface
    /// or a request changed.
    public var changes: [Step] {
        var before: [Reading] = []
        return steps.filter { step in
            let shown = graph.surfaces.compactMap { graph.outputs[$0] }.map { step.frame[$0] }
            defer { before = shown }
            return step.isRecorded || shown != before
        }
    }

    /// The step at a time: the last at or before it. `#3` is the third recorded one, which tells
    /// moments of the same time apart, and `end` is the last.
    public func step(at text: String) throws -> Step {
        if text == "end", let last = steps.last { return last }
        let recorded = steps.filter(\.isRecorded)
        if text.hasPrefix("#") {
            guard let number = Int(text.dropFirst()), recorded.indices.contains(number - 1) else { throw ProgramError("there is no moment \(text), there are \(recorded.count)") }
            return recorded[number - 1]
        }
        guard let time = Double(text) else { throw ProgramError("\"\(text)\" is not a time, a moment like #3, or end") }
        guard let step = steps.last(where: { $0.moment.at <= time }) else { throw ProgramError("the recording starts at \(steps[0].moment.at)") }
        return step
    }
}
