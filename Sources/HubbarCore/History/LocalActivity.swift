import Foundation

/// One client invocation up to handback. Helpers have their own sessions.
struct TurnID: Hashable, Sendable, Codable {
    let session: String
    let turn: String
}

struct TurnActivity: Sendable, Codable {
    enum Ending: Sendable, Codable { case completed, cancelled, incomplete }

    let id: TurnID
    let start: Date
    var end: Date?
    var ending: Ending?
    var origin: DecisionEvidence.Origin?
}

struct LocalRequest: Hashable, Sendable, Codable {
    let session: String
    let turn: TurnID?
    let event: UsageEvent
}

/// Feed successive bytes of one JSONL file. On rotation or truncation discard this
/// value and replay the replacement. Only complete lines advance the cursor.
struct LocalActivity: Sendable, Codable {
    enum Client: Sendable, Codable, Equatable {
        case codex(session: String)
        case claude(session: String)
    }

    let client: Client
    private(set) var offset = 0
    private(set) var requests: [String: LocalRequest] = [:]
    private(set) var turns: [TurnID: TurnActivity] = [:]
    private var active: TurnID?
    private var model: String?
    private var total = 0
    private var generation = 0
    private var sessionOrigin: DecisionEvidence.Origin?

    init(_ client: Client) { self.client = client }

    /// After archiving a batch only the open turn and decoder state are
    /// needed to interpret the next bytes, even after a process restart.
    mutating func retainCursor() {
        requests.removeAll()
        turns = turns.filter { $0.key == active }
    }

    /// The caller reads from offset, so an unfinished line is retried on the next read.
    mutating func consume(_ data: Data) {
        let decoder = JSONDecoder()
        var start = data.startIndex
        while let end = data[start...].firstIndex(of: 10) {
            let line = data[start..<end]
            start = end + 1
            switch client {
            case let .codex(session):
                guard let row = try? decoder.decode(CodexLine.self, from: line),
                      let date = parseTimestamp(row.timestamp) else { continue }
                codex(row, session: session, at: date)
            case let .claude(session):
                guard let row = try? decoder.decode(ClaudeCodeLine.self, from: line),
                      row.type == "assistant", let date = parseTimestamp(row.timestamp),
                      let message = row.message, let usage = message.usage,
                      let model = message.model, model != "<synthetic>" else { continue }
                let event = UsageEvent(id: "claude-code:\(message.id)", timestamp: date, account: nil, model: model, tokens: usage.tokens)
                // A user row can be a tool result. A session is not evidence of handback.
                requests[event.id] = LocalRequest(session: row.agentId ?? row.sessionId ?? session, turn: nil, event: event)
            }
        }
        offset += start - data.startIndex
    }

    private mutating func codex(_ row: CodexLine, session: String, at date: Date) {
        let payload = row.payload
        let id = payload.turn_id.map { TurnID(session: session, turn: $0) }
        if row.type == "session_meta" {
            switch payload.source {
            case .interactive: sessionOrigin = .voluntary
            case .helper: sessionOrigin = .helper
            default: sessionOrigin = nil
            }
            return
        }
        if row.type == "turn_context" {
            model = payload.model
            return
        }
        guard row.type == "event_msg" else { return }
        switch payload.type {
        case "task_started":
            guard let id, turns[id] == nil else { return }
            if let active {
                turns[active]?.end = date
                turns[active]?.ending = .incomplete
            }
            active = id
            model = nil
            turns[id] = TurnActivity(id: id, start: date, origin: sessionOrigin == .helper ? .helper : nil)
        case "user_message":
            if let active, sessionOrigin == .voluntary, id == nil || id == active {
                turns[active]?.origin = .voluntary
            }
        case "task_complete", "turn_aborted":
            guard let active, id == active else { return }
            turns[active]?.end = date
            turns[active]?.ending = payload.type == "task_complete" ? .completed : .cancelled
            self.active = nil
        case "token_count":
            guard let info = payload.info, info.total.total != total else { return }
            if info.total.total < total { generation += 1 }
            total = info.total.total
            guard let model, total > 0 else { return }
            let key = "codex:\(session):\(generation):\(total)"
            let event = UsageEvent(id: key, timestamp: date, account: nil, model: model, tokens: info.last.tokens)
            requests[key] = LocalRequest(session: session, turn: active, event: event)
        default: break
        }
    }
}
