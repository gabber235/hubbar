import Foundation
import Testing
@testable import HubbarCore

struct EvidenceStoreTests {
    private let time = Date(timeIntervalSince1970: 1_800_000_000)
    private let stream = UUID()
    private let identity = UUID()
    private let client = LocalActivity.Client.codex(session: "s")

    private func temporary(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appending(path: "offline.sqlite"))
    }

    private func decision(_ seconds: Double = 0) -> DecisionEvidence {
        DecisionEvidence(id: UUID(), time: time.addingTimeInterval(seconds))
    }

    @Test func revisionsRespectBothArrivalAndCaptureOrder() throws {
        try temporary { file in
            let store = try EvidenceStore(file: file)
            var event = UsageEvent(id: "keeper:x", timestamp: time.addingTimeInterval(-15),
                                   account: AccountID(rawValue: "a"), model: "gpt", tokens: .init(input: 5, output: 1))
            try store.recordKeeper([event], arrived: time)
            let first = decision()
            try store.capture(first)
            event.account = AccountID(rawValue: "b")
            try store.recordKeeper([event], arrived: time)
            var second = decision()
            second.credits = 0
            second.active = []
            try store.capture(second)
            event.tokens.output = 9
            try store.recordKeeper([event], arrived: time.addingTimeInterval(10))
            let earlier = decision(1)
            try store.capture(earlier)
            let later = decision(12)
            try store.capture(later)

            let reopened = try EvidenceStore(file: file)
            let original = try #require(try reopened.snapshot(first.id))
            #expect(original.keeper.events.first?.account?.rawValue == "a")
            #expect(original.facts.credits == nil && original.facts.active == nil)
            #expect(original.facts.origin == nil && original.facts.route == nil)
            let corrected = try #require(try reopened.snapshot(second.id))
            #expect(corrected.facts.credits == 0 && corrected.facts.active == [])
            #expect(corrected.keeper.events.first?.account?.rawValue == "b")
            #expect(try reopened.snapshot(earlier.id)?.keeper.events.first?.tokens.output == 1)
            #expect(try reopened.snapshot(later.id)?.keeper.events == [event])
            #expect(throws: (any Error).self) { try reopened.capture(first) }
        }
    }

    @Test func restartResumesAtLastNewlineWithActiveTurnAndCounter() throws {
        try temporary { file in
            let start = #"{"timestamp":"2026-11-21T07:59:59Z","type":"event_msg","payload":{"type":"task_started","turn_id":"t","text":"private-marker"}}"#
            let end = #"{"timestamp":"2026-11-21T08:06:00Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t"}}"#
            let lines = try fixture("codex", extension: "jsonl").split(separator: 10)
            let prefix = Data((start + "\n").utf8) + Data(lines.prefix(4).joined(separator: [10])) + Data([10])
            let final = prefix + Data(lines.dropFirst(4).joined(separator: [10])) + Data(("\n" + end + "\n").utf8)
            let early = decision()
            do {
                let store = try EvidenceStore(file: file)
                let offset = try store.ingest(final.prefix(prefix.count + 12), stream: stream, identity: identity,
                                              client: client, arrived: time)
                #expect(offset == prefix.count)
                try store.capture(early)
            }
            let store = try EvidenceStore(file: file)
            for _ in 0..<2 {
                let offset = try store.ingest(final, stream: stream, identity: identity, client: client, arrived: time)
                #expect(offset == final.count)
            }
            let late = decision()
            try store.capture(late)
            let before = try #require(try store.snapshot(early.id))
            #expect(before.requests.count == 1)
            #expect(before.turns.first?.end == nil)
            let after = try #require(try store.snapshot(late.id))
            #expect(after.requests.count == 2)
            #expect(after.requests.allSatisfy { $0.turn?.turn == "t" })
            #expect(after.turns.first?.ending == .completed)
            #expect(try Data(contentsOf: file).range(of: Data("private-marker".utf8)) == nil)
        }
    }

    @Test func replacementTruncationAndRegrowthDiscardStaleState() throws {
        try temporary { file in
            let store = try EvidenceStore(file: file)
            let data = try fixture("codex", extension: "jsonl") + Data([10])
            let unknown = Data(repeating: 10, count: data.count + 1)
            let newID = UUID()
            for (image, inode, count) in [(data, identity, 2), (unknown, identity, 0), (data, identity, 2),
                                           (Data(), identity, 0), (data, identity, 2), (unknown, newID, 0)] {
                try store.ingest(image, stream: stream, identity: inode, client: client, arrived: time)
                let facts = decision()
                try store.capture(facts)
                #expect(try store.snapshot(facts.id)?.requests.count == count)
            }
        }
    }

    @Test func retentionAndFutureReadings() throws {
        try temporary { file in
            let store = try EvidenceStore(file: file)
            var facts = decision()
            facts.readings = [.init(account: AccountID(rawValue: "a"), seconds: 18000,
                                    observedAt: time.addingTimeInterval(1), usedPercent: 0, reset: nil)]
            #expect(throws: EvidenceStore.Failure.futureReading) { try store.capture(facts) }
            let prior = decision()
            try store.ingest(try fixture("codex", extension: "jsonl"), stream: stream,
                             identity: identity, client: client, arrived: time)
            try store.capture(prior)
            let later = decision(29 * 86400)
            try store.capture(later)
            #expect(try store.snapshot(prior.id) == nil)
            #expect(try store.snapshot(later.id)?.requests.isEmpty == true)
            #expect(throws: EvidenceStore.Failure.expired) { try store.capture(prior) }
        }
    }

    @Test func outOfOrderAppendCannotBorrowLaterParserState() throws {
        try temporary { file in
            let bytes = try fixture("codex", extension: "jsonl")
            let data = bytes + Data([10])
            let prefix = Data(data.split(separator: 10).prefix(2).joined(separator: [10])) + Data([10])
            try EvidenceStore(file: file).ingest(prefix, stream: stream, identity: identity, client: client, arrived: time)
            let store = try EvidenceStore(file: file)
            #expect(throws: EvidenceStore.Failure.outOfOrder) {
                _ = try store.ingest(data, stream: stream, identity: identity, client: client,
                                     arrived: time.addingTimeInterval(-1))
            }
            let before = decision(-1)
            try store.capture(before)
            #expect(try store.snapshot(before.id)?.requests.isEmpty == true)
            try store.ingest(data, stream: stream, identity: identity, client: client, arrived: time)
            let after = decision()
            try store.capture(after)
            #expect(try store.snapshot(after.id)?.requests.count == 2)
        }
    }

    /// Thirty completed one-dollar turns plus one worker with its call still
    /// ahead. Both windows can cover either worker alone, but not both.
    private func seed(_ store: EvidenceStore) throws -> DecisionEvidence {
        let account = AccountID(rawValue: "a")
        let prior = time.addingTimeInterval(-604800)
        var facts = decision()
        facts.coveredSince = time.addingTimeInterval(-15 * 86400)
        facts.route = [account]
        facts.active = [TurnID(session: "s", turn: "running")]
        facts.credits = 0
        for date in [prior, time] {
            for length in [WindowLength.fiveHours, .weekly] {
                facts.readings.append(.init(account: account, seconds: length.seconds, observedAt: date,
                                            usedPercent: 95, reset: date.addingTimeInterval(60)))
            }
        }
        let previous = UsageEvent(id: "keeper:prior", timestamp: prior, account: account, model: "gpt",
                                  tokens: .init(input: 0, output: 3_000_000))
        try store.recordKeeper([previous], arrived: prior)
        var log = ""
        var events: [UsageEvent] = []
        func line(_ date: Date, _ payload: String, kind: String = "event_msg") {
            log += #"{"timestamp":"\#(date.ISO8601Format())","type":"\#(kind)","payload":\#(payload)}"# + "\n"
        }
        for i in 1...30 {
            let start = time.addingTimeInterval(Double(i - 31) * 180)
            let call = start.addingTimeInterval(2)
            line(start, #"{"type":"task_started","turn_id":"\#(i)"}"#)
            line(start, #"{"model":"gpt"}"#, kind: "turn_context")
            let usage = #"{"input_tokens":0,"cached_input_tokens":0,"output_tokens":100000,"total_tokens":\#(i * 100000)}"#
            line(call, #"{"type":"token_count","info":{"total_token_usage":\#(usage),"last_token_usage":\#(usage)}}"#)
            line(start.addingTimeInterval(4), #"{"type":"task_complete","turn_id":"\#(i)"}"#)
            events.append(UsageEvent(id: "keeper:\(i)", timestamp: call, account: account, model: "gpt",
                                     tokens: .init(input: 0, output: 100_000)))
        }
        line(time.addingTimeInterval(-1), #"{"type":"task_started","turn_id":"running"}"#)
        try store.recordKeeper(events, arrived: time)
        try store.ingest(Data(log.utf8), stream: stream, identity: identity, client: client, arrived: time)
        return facts
    }

    @Test func frozenEvidenceReplaysBothLimitsUntilRequiredHistoryExpires() throws {
        try temporary { file in
            let store = try EvidenceStore(file: file)
            let facts = try seed(store)
            try store.capture(facts)
            let reopened = try EvidenceStore(file: file)
            let captured = try #require(try reopened.snapshot(facts.id))
            guard case let .paths(paths) = captured.simulateStart() else { Issue.record("Expected paired paths"); return }
            #expect(!paths.isEmpty)
            #expect(paths.allSatisfy {
                $0.continuing.interrupted == nil && $0.ignoringWorkers.interrupted == nil
                    && $0.starting.interrupted == time.addingTimeInterval(2)
                    && $0.starting.blocked == [.fiveHours, .weekly]
            })
            try reopened.capture(decision(22 * 86400))
            let partial = try #require(try reopened.snapshot(facts.id))
            #expect(partial.keeper.events.count == 30)
            guard case .missingCoverage = partial.simulateStart() else { Issue.record("Used expired history"); return }
        }
    }

    @Test func incompleteEvidenceAbstainsInsteadOfChoosingDefaults() throws {
        try temporary { file in
            let store = try EvidenceStore(file: file)
            let facts = try seed(store)
            func replay(_ change: (inout DecisionEvidence) -> Void) throws -> StartDecision.Result {
                let fresh = DecisionEvidence(id: UUID(), time: time, coveredSince: facts.coveredSince,
                                             active: facts.active, route: facts.route, credits: facts.credits, readings: facts.readings)
                var modified = fresh
                change(&modified)
                try store.capture(modified)
                return try #require(try store.snapshot(modified.id)).simulateStart()
            }
            guard case .missingCoverage = try replay({ $0.coveredSince = nil }),
                  case .missingCoverage = try replay({ $0.active = nil }),
                  case .unavailableBalance = try replay({ $0.credits = nil }),
                  case .unavailableBalance = try replay({ $0.readings.removeLast() }),
                  case .unavailableBalance = try replay({ $0.route = nil })
            else { Issue.record("Missing evidence gave an actionable decision"); return }
        }
    }
}
