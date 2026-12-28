import Foundation

/// One time an agent worked, from when it got a message until it handed control back.
public struct WorkRun: Hashable, Sendable {
    public var id: String
    /// The thread it ran in, and the thread all of this started from: a helper's work is part of the
    /// piece of work it was started for.
    public var thread: String
    public var piece: String
    public var title: String
    public var project: String?
    public var provider: Provider
    public var start: Date
    /// Nil while it runs.
    public var end: Date?
    /// Whether it came to its end by itself, so it shows what such a run costs.
    public var isComplete: Bool
    /// List price dollars of the tokens it reported itself. A client does more than it reports, such
    /// as its safety checks, so this only says how a charge is shared with what ran beside it.
    public var reported: Double?
    /// The connected machine it ran on, or nil for this Mac when that is not one of them.
    public var machine: String?

    public init(id: String, thread: String, piece: String, title: String, project: String? = nil, provider: Provider, start: Date, end: Date?, isComplete: Bool = true, reported: Double? = nil, machine: String? = nil) {
        self.id = id
        self.thread = thread
        self.piece = piece
        self.title = title
        self.project = project
        self.provider = provider
        self.start = start
        self.end = end
        self.isComplete = isComplete
        self.reported = reported
        self.machine = machine
    }
}

/// What one request cost, at list price.
public struct Charge: Hashable, Sendable {
    public var at: Date
    public var provider: Provider
    public var dollars: Double

    public init(at: Date, provider: Provider, dollars: Double) {
        self.at = at
        self.provider = provider
        self.dollars = dollars
    }
}
