import Foundation

/// A thread nothing is at work on now, that goes on by itself once something is done.
public struct WaitingThread: Hashable, Sendable {
    public enum Cause: String, Sendable {
        /// Something it started and lets run, such as a test run.
        case task
        /// The checks of a pull request, or that it merges.
        case checks, merge
        /// Another thread that works for it.
        case helper
    }

    public var thread: String
    /// The thread all of this started from, as in `WorkRun`.
    public var piece: String
    public var title: String
    public var project: String?
    public var provider: Provider
    public var cause: Cause
    /// Which pull request, such as "studio/atlas#41".
    public var about: String?
    public var since: Date
    /// As `WorkRun.machine`.
    public var machine: String?

    public init(thread: String, piece: String, title: String, project: String? = nil, provider: Provider, cause: Cause, about: String? = nil, since: Date, machine: String? = nil) {
        self.thread = thread
        self.piece = piece
        self.title = title
        self.project = project
        self.provider = provider
        self.cause = cause
        self.about = about
        self.since = since
        self.machine = machine
    }

    /// One for each piece of work that only waits: what a helper waits for says more than that there
    /// is a helper, and the latest says most.
    public static func perPiece(_ all: [WaitingThread], without busy: Set<String>) -> [WaitingThread] {
        func weight(_ one: WaitingThread) -> (Int, Date) { (one.cause == .helper ? 0 : 1, one.since) }
        return Dictionary(grouping: all.filter { !busy.contains($0.piece) }, by: \.piece).values
            .compactMap { $0.max { weight($0) < weight($1) } }
            .sorted { ($0.since, $0.piece) > ($1.since, $1.piece) }
    }
}
