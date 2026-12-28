import Foundation

/// One turn of an agent as T3 Code writes it down: read from its database on this Mac, or told by the
/// `hubbar-node` of another machine.
struct AgentTurn: Decodable {
    var id: String
    var thread: String
    var piece: String
    var title: String
    var project: String?
    var driver: String?
    var model: String?
    var status: String
    var start: String
    var end: String?
    var input: Double?
    var output: Double?
    var cacheRead: Double?
    var cacheWrite: Double?

    enum CodingKeys: String, CodingKey {
        case id, thread, piece, title, project, driver, model, status
        case start = "started_at", end = "completed_at"
        case input = "input_tokens", output = "output_tokens", cacheRead = "cache_read_tokens", cacheWrite = "cache_write_tokens"
    }

    /// Nil for an agent hubbar has no budgets of, and for one that was cut off.
    var run: WorkRun? {
        guard let provider = Provider(driver: driver), let start = Date(written: start) else { return nil }
        let end = end.flatMap(Date.init(written:))
        // Without an end it only counts while it says it runs: one cut off by a crash has neither.
        guard end != nil || status == "running" else { return nil }
        return WorkRun(id: id, thread: thread, piece: piece, title: title, project: project, provider: provider, start: start, end: end, isComplete: status == "completed", reported: reported)
    }

    private var reported: Double? {
        func tokens(_ amount: Double?) -> Int? { amount.flatMap { Int(exactly: $0.rounded()) } }
        guard let model, let input = tokens(input), let output = tokens(output) else { return nil }
        let read = tokens(cacheRead) ?? 0, write = tokens(cacheWrite) ?? 0
        // Its input counts what came from the cache as well.
        return ListPrice.of(model: model).dollars(TokenCounts(input: max(0, input - read - write), output: output, cacheRead: read, cacheWrite: write))
    }
}

/// One reason a thread waits, as T3 Code writes it down.
struct AgentWait: Decodable {
    var thread: String
    var piece: String
    var title: String
    var project: String?
    var driver: String?
    var kind: String
    var about: String?
    var since: String

    /// Nil for an agent hubbar has no budgets of, and for a reason it does not know.
    var waiting: WaitingThread? {
        guard let provider = Provider(driver: driver), let cause = WaitingThread.Cause(rawValue: kind), let since = Date(written: since) else { return nil }
        return WaitingThread(thread: thread, piece: piece, title: title, project: project, provider: provider, cause: cause, about: about, since: since)
    }
}

private extension Provider {
    init?(driver: String?) {
        switch driver {
        case "claudeAgent": self = .claude
        case "codex": self = .codex
        default: return nil
        }
    }
}

private extension Date {
    init?(written text: String) {
        guard let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) else { return nil }
        self = date
    }
}
