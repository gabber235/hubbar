import Foundation
import Testing
@testable import HubbarCore

struct LocalLogImportTests {
    let store = try! HistoryStore(file: nil)
    let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "hubbar-import-\(UUID().uuidString)")
        let claude = home.appending(path: ".claude/projects/some-project")
        let codex = home.appending(path: ".codex/sessions/2026/11/21")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try fixture("claude-code", extension: "jsonl").write(to: claude.appending(path: "session.jsonl"))
        try fixture("codex", extension: "jsonl").write(to: codex.appending(path: "rollout-1.jsonl"))
    }

    func keeperStarts(_ iso: String) throws {
        try store.insert([UsageEvent(id: "keeper:1", timestamp: date(iso), account: nil, model: "m", tokens: TokenCounts())])
    }

    @Test func waitsForUsageKeeperToSetTheCutoff() throws {
        #expect(try LocalLogImport(home: home).runIfNeeded(into: store) == nil)
    }

    @Test func importsOnlyWhatPrecedesUsageKeeperOnce() throws {
        // Claude Code events are on 20 Nov, Codex on 21 Nov; Usage Keeper starts in between.
        try keeperStarts("2026-11-21T00:00:00Z")
        #expect(try LocalLogImport(home: home).runIfNeeded(into: store) == 2)
        let ids = try store.events(from: .distantPast, to: .distantFuture).map(\.id)
        #expect(ids == ["claude-code:msg_one", "claude-code:msg_two", "keeper:1"])
        #expect(try LocalLogImport(home: home).runIfNeeded(into: store) == nil)
    }
}
