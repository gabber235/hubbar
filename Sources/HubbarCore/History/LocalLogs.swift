import Foundation

/// Reads usage from the session logs Claude Code and Codex write on this machine, to fill in the
/// history from before Usage Keeper started recording. These logs only know the model, not which
/// hub account served it, so their events carry no account.
public enum LocalLogs {
    /// Claude Code writes one JSON line per content block of each reply, every line repeating the
    /// reply's usage. One event per reply, keyed by the message id; a reply streamed over several
    /// lines keeps its last (complete) usage.
    public static func claudeCode(_ data: Data) -> [UsageEvent] {
        var byMessage: [String: UsageEvent] = [:]
        var order: [String] = []
        for line in lines(data, containing: #""usage""#) {
            guard let entry = try? JSONDecoder().decode(ClaudeCodeLine.self, from: line),
                  entry.type == "assistant",
                  let message = entry.message, let usage = message.usage, let model = message.model,
                  model != "<synthetic>",
                  let timestamp = parseTimestamp(entry.timestamp)
            else { continue }
            let event = UsageEvent(
                id: "claude-code:\(message.id)",
                timestamp: timestamp,
                account: nil,
                model: model,
                tokens: usage.tokens
            )
            if byMessage.updateValue(event, forKey: message.id) == nil { order.append(message.id) }
        }
        return order.compactMap { byMessage[$0] }
    }

    /// Codex logs a running token count after each model call, sometimes repeating the same count.
    /// A call is a count whose session total grew; its own tokens are `last_token_usage`. The model
    /// comes from the latest turn context. `session` names the log file, so ids stay unique.
    public static func codex(_ data: Data, session: String) -> [UsageEvent] {
        var model = "gpt"
        var total = 0
        var events: [UsageEvent] = []
        for line in lines(data, containing: #""type""#) {
            guard let entry = try? JSONDecoder().decode(CodexLine.self, from: line) else { continue }
            if entry.type == "turn_context", let name = entry.payload.model {
                model = name
                continue
            }
            guard entry.type == "event_msg", entry.payload.type == "token_count",
                  let info = entry.payload.info, info.total.total > total,
                  let timestamp = parseTimestamp(entry.timestamp)
            else { continue }
            total = info.total.total
            let last = info.last
            events.append(UsageEvent(
                id: "codex:\(session):\(total)",
                timestamp: timestamp,
                account: nil,
                model: model,
                tokens: last.tokens
            ))
        }
        return events
    }

    /// The lines that contain `marker`, skipping the rest without decoding them.
    private static func lines(_ data: Data, containing marker: String) -> [Data] {
        let marker = Data(marker.utf8)
        return data.split(separator: UInt8(ascii: "\n")).filter { $0.range(of: marker) != nil }
    }
}

// MARK: Wire formats

struct ClaudeCodeLine: Decodable {
    let type: String
    let timestamp: String
    let message: Message?
    let sessionId: String?
    let agentId: String?

    struct Message: Decodable {
        let id: String
        let model: String?
        let usage: Usage?
    }

    struct Usage: Decodable {
        let input: Int
        let output: Int
        var tokens: TokenCounts {
            TokenCounts(input: input, output: output, cacheRead: cacheRead ?? 0, cacheWrite: cacheWrite ?? 0)
        }

        let cacheRead: Int?
        let cacheWrite: Int?

        enum CodingKeys: String, CodingKey {
            case input = "input_tokens"
            case output = "output_tokens"
            case cacheRead = "cache_read_input_tokens"
            case cacheWrite = "cache_creation_input_tokens"
        }
    }
}

struct CodexLine: Decodable {
    let timestamp: String
    let type: String
    let payload: Payload

    struct Payload: Decodable {
        let type: String?
        let model: String?
        let info: Info?
        let turn_id: String?
        let source: SessionSource?
    }

    /// Decode only the origin discriminator. No messages or instructions.
    enum SessionSource: Decodable {
        case interactive, helper, unknown

        private enum Keys: String, CodingKey { case subagent }

        init(from decoder: Decoder) throws {
            if let value = try? decoder.singleValueContainer().decode(String.self) {
                self = ["cli", "vscode"].contains(value) ? .interactive : .unknown
            } else if let keys = try? decoder.container(keyedBy: Keys.self), keys.contains(.subagent) {
                self = .helper
            } else {
                self = .unknown
            }
        }
    }

    struct Info: Decodable {
        let total: Usage
        let last: Usage

        enum CodingKeys: String, CodingKey {
            case total = "total_token_usage"
            case last = "last_token_usage"
        }
    }

    struct Usage: Decodable {
        let input: Int
        // Codex includes cache reads and writes in input.
        var tokens: TokenCounts {
            TokenCounts(input: max(0, input - cached - (cacheWrite ?? 0)), output: output,
                        cacheRead: cached, cacheWrite: cacheWrite ?? 0)
        }

        let cached: Int
        let cacheWrite: Int?
        let output: Int
        let total: Int

        enum CodingKeys: String, CodingKey {
            case input = "input_tokens"
            case cached = "cached_input_tokens"
            case cacheWrite = "cache_write_input_tokens"
            case output = "output_tokens"
            case total = "total_tokens"
        }
    }
}
