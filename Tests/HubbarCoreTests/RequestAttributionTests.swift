import Foundation
import Testing
@testable import HubbarCore

struct RequestAttributionTests {
    let now = Date(timeIntervalSince1970: 1234)

    func event(_ id: String, _ seconds: Double = 0, account: String? = nil) -> UsageEvent {
        UsageEvent(id: id, timestamp: now.addingTimeInterval(seconds), account: account.map(AccountID.init(rawValue:)),
                   model: "gpt", tokens: TokenCounts(input: 100, output: 20))
    }

    func request(_ id: String, _ seconds: Double = 0) -> LocalRequest {
        LocalRequest(session: "s", turn: nil, event: event(id, seconds))
    }

    func snapshot(_ events: [UsageEvent]) -> KeeperSnapshot {
        KeeperSnapshot(revisions: events.map { .init(event: $0, observedAt: $0.timestamp) }, asOf: now.addingTimeInterval(300))
    }

    @Test func switchingAccountsAndRepeatedSyncCountEachChargeOnce() {
        let a = event("keeper:a", account: "a")
        let b = event("keeper:b", 200, account: "b")
        let first = request("first", 10)
        let result = RequestAttribution(requests: [first, first, request("next", 202)], keeper: snapshot([a, a, b, first.event]))
        #expect(result.byRequest == ["first": a, "next": b])
        #expect(result.unmatchedSpend == 0)
    }

    @Test func ambiguityInEitherDirectionRevokesLinks() {
        let a = event("keeper:a", account: "a")
        let b = event("keeper:b", 100, account: "b")
        let two = RequestAttribution(requests: [request("one")], keeper: snapshot([a, b]))
        #expect(two.byRequest.isEmpty)
        #expect(two.unmatchedSpend == a.dollars + b.dollars)
        let collision = RequestAttribution(requests: [request("one"), request("two", -100)], keeper: snapshot([a, b]))
        #expect(collision.byRequest.isEmpty)
        #expect(RequestAttribution(requests: [request("late", 120)], keeper: snapshot([a])).byRequest.isEmpty)
    }

    @Test func partialLineStreamingAndToolReplies() throws {
        let data = try fixture("claude-code", extension: "jsonl")
        var activity = LocalActivity(.claude(session: "s"))
        activity.consume(data.prefix(130))
        activity.consume(data.dropFirst(activity.offset))
        #expect(activity.requests.count == 2)
        #expect(activity.requests["claude-code:msg_one"]?.event.tokens.output == 420)
        #expect(activity.turns.isEmpty)
    }

    @Test func codexTracksHandbackAndCounterResets() throws {
        let start = #"{"timestamp":"2026-11-21T08:00:00Z","type":"event_msg","payload":{"type":"task_started","turn_id":"t"}}"#
        let end = #"{"timestamp":"2026-11-21T08:06:00Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t"}}"#
        var activity = LocalActivity(.codex(session: "s"))
        let data = try fixture("codex", extension: "jsonl")
        activity.consume(Data((start + "\n").utf8) + data + Data(("\n" + end + "\n").utf8))
        let id = TurnID(session: "s", turn: "t")
        #expect(activity.turns[id]?.ending == .completed)
        #expect(activity.requests.count == 2)
        #expect(activity.requests.values.allSatisfy { $0.turn == id })
        #expect(Set(activity.requests.values.map(\.event.tokens)) == Set(LocalLogs.codex(data, session: "s").map(\.tokens)))
        activity.consume(data + Data("\n".utf8))
        #expect(activity.requests.count == 4)
    }

    @Test func conflictingLocalIdentityCannotBorrowTheOnlyMatchingCharge() {
        let first = request("same")
        let conflicting = request("same", 500)
        let keeper = snapshot([event("keeper:a", account: "a")])
        let later = KeeperSnapshot(revisions: keeper.events.map { .init(event: $0, observedAt: now) },
                                   asOf: now.addingTimeInterval(600))
        let links = RequestAttribution(requests: [first, conflicting], keeper: later)
        #expect(links.byRequest.isEmpty)
        #expect(links.unmatchedSpend == keeper.events.first?.dollars)
    }

    @Test func equalTimeCallsKeepTheSameOrderAcrossReplays() {
        let first = request("a"), second = request("b"), older = request("c", -1)
        for batch in [[first, second, older], [second, older, first, second]] {
            let ordered = EvidenceStore.Snapshot.orderedCalls(batch)
            #expect(ordered.map(\.event.id) == ["c", "a", "b"])
        }
    }
}
