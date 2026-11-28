import Foundation
import Testing
@testable import HubbarCore

struct LocalLogsTests {
    @Test func claudeCodeKeepsOneEventPerReplyWithItsFinalUsage() throws {
        let events = LocalLogs.claudeCode(try fixture("claude-code", extension: "jsonl"))

        #expect(events.map(\.id) == ["claude-code:msg_one", "claude-code:msg_two"])
        #expect(events[0].tokens == TokenCounts(input: 3, output: 420, cacheRead: 5000, cacheWrite: 200))
        #expect(events[0].timestamp == date("2026-11-20T10:00:06Z"))
        #expect(events[0].account == nil)
        #expect(events[1].model == "claude-haiku-5-5")
        #expect(events[1].tokens == TokenCounts(input: 50, output: 7))
    }

    @Test func codexCountsEachCallOnceWithTheModelOfItsTurn() throws {
        let events = LocalLogs.codex(try fixture("codex", extension: "jsonl"), session: "rollout-1")

        #expect(events.map(\.id) == ["codex:rollout-1:1020", "codex:rollout-1:2550"])
        #expect(events.map(\.model) == ["gpt-6-luna", "gpt-6.1-sol"])
        #expect(events[0].tokens == TokenCounts(input: 1000, output: 20))
        #expect(events[1].tokens == TokenCounts(input: 500, output: 30, cacheRead: 900, cacheWrite: 100))
        #expect(events[1].timestamp == date("2026-11-21T08:05:03Z"))
    }
}
