import Foundation
import Testing
@testable import HubbarCore

struct PredictionEvaluationTests {
    let now = date("2026-12-01T10:00:00Z")
    let id = AccountID(rawValue: "a")

    func frame(at time: Date, source: String? = nil, balanceAt: Date? = nil) throws -> PredictionEvaluation.Frame {
        let account = Account(id: id, provider: .codex, label: "", status: .active, requestsServed: 0, recentRequests: [])
        var pools = [Pool(id: "main", name: "", accounts: [id], overflow: source)]
        if let source { pools.append(Pool(id: source, name: "", accounts: [], credits: source)) }
        let balances = balanceAt.map { [CreditSnapshot(sourceID: source ?? "", provider: .openRouter,
                                                       name: "", observedAt: $0, remainingDollars: 12)] } ?? []
        let windows = [WindowLength.fiveHours, .weekly].map {
            QuotaWindow(length: $0, usedPercent: 70, resetsAt: time.addingTimeInterval(3600))
        }
        return try #require(PredictionEvaluation.Frame(pools: pools, accounts: [account], quotas: [id: windows],
                                                       observed: [id: time], balances: balances))
    }

    @Test func restartOnlyBridgesFreshContinuousEvidenceOnTheSameRoute() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = HandClock(now)
        let file = dir.appending(path: "evaluation.sqlite")
        func poll(_ delay: Double, source: String? = nil, credit: Date? = nil) async throws -> DecisionEvidence {
            clock.advance(delay)
            let observer = PredictionEvaluation(file: file, logs: dir, clock: clock.clock)
            let frame = try frame(at: clock.now, source: source, balanceAt: credit)
            _ = try await observer.observe(frame, batch: [], arrived: clock.now)
            let store = try EvidenceStore(file: file)
            return try #require(try store.decisions().last)
        }
        let first = try await poll(0)
        let next = try await poll(300)
        #expect(first.coveredSince == now && next.coveredSince == now)
        let gap = try await poll(360)
        #expect(gap.coveredSince == gap.time)
        let changed = try await poll(2, source: "paid", credit: now)
        #expect(changed.coveredSince == changed.time)
        #expect(changed.credits == nil)
        let paid = try await poll(1, source: "paid", credit: clock.now)
        #expect(paid.credits == 12 && paid.coveredSince == changed.time)
        let lost = PredictionEvaluation(file: file, logs: dir, clock: clock.clock)
        _ = try await lost.observe(nil, batch: nil, arrived: clock.now)
        let resumed = try await poll(1, source: "paid")
        #expect(resumed.coveredSince == resumed.time && resumed.credits == nil)
    }

    func turns(_ source: String, user: Bool) -> [TurnActivity] {
        let log = [
            #"{"type":"session_meta","timestamp":"2026-12-01T10:01:00Z","payload":{"source":\#(source)}}"#,
            #"{"type":"event_msg","timestamp":"2026-12-01T10:01:01Z","payload":{"type":"task_started","turn_id":"t"}}"#,
            user ? #"{"type":"event_msg","timestamp":"2026-12-01T10:01:02Z","payload":{"type":"user_message"}}"# : "",
            #"{"type":"event_msg","timestamp":"2026-12-01T10:01:03Z","payload":{"type":"task_complete","turn_id":"t"}}"#, ""
        ].joined(separator: "\n")
        var activity = LocalActivity(.codex(session: source))
        activity.consume(Data(log.utf8))
        return Array(activity.turns.values)
    }

    @Test func compareOnlyFullyMonitoredHoursWithIdentifiedStarts() {
        let calendar = Calendar(identifier: .gregorian)
        let frames = (0...12).map { i in
            var facts = DecisionEvidence(id: UUID(), time: now + Double(i * 300), coveredSince: now, active: [], route: [id])
            facts.readings = [18000, 604800].map {
                .init(account: id, seconds: $0, observedAt: facts.time, usedPercent: 90, reset: now + 7200)
            }
            return facts
        }
        let human = turns(#""cli""#, user: true)
        let helper = turns(#"{"subagent":"review"}"#, user: true)
        let unknown = turns(#""app-server""#, user: true)
        #expect(human.first?.ending == .completed)
        #expect(helper.first?.origin == .helper)
        #expect(turns(#""cli""#, user: false).first?.origin == nil)
        let monitored = StartExposure.monitored(frames, turns: human + helper, calendar: calendar)
        #expect(monitored.first?.voluntaryStarts == 1)
        #expect(StartExposure.monitored(frames, turns: [], calendar: calendar).first?.voluntaryStarts == 0)
        #expect(StartExposure.monitored(frames, turns: unknown, calendar: calendar).isEmpty)
        var gap = frames
        gap.remove(at: 4)
        #expect(StartExposure.monitored(gap, turns: [], calendar: calendar).isEmpty)
    }

    @Test func laterKeeperUsageAndUnsyncedLimitsInvalidateOldRoom() {
        let prior = now - 604800
        let observations = [prior, now].flatMap { time in
            [WindowLength.fiveHours, .weekly].map {
                QuotaSample(account: id, observedAt: time, window: QuotaWindow(length: $0, usedPercent: 50, resetsAt: time + 600))
            }
        }
        func budget(_ samples: [QuotaSample], _ dates: [Date], _ at: Date) -> ShadowBudget? {
            let revisions = dates.map { time in
                KeeperSnapshot.Revision(event: UsageEvent(id: "keeper:\(time)", timestamp: time, account: id, model: "gpt",
                                                          tokens: .init(input: 0, output: 100000)), observedAt: time)
            }
            return ShadowBudget(route: [id], credits: 0, readings: samples,
                                keeper: KeeperSnapshot(revisions: revisions, asOf: at), historyStart: prior - 604800, freshness: 330)
        }
        #expect(budget(observations, [prior, now], now + 1) != nil)
        #expect(budget(observations, [prior, now, now + 1], now + 2) == nil)
        #expect(budget(observations, [prior, now], now + 331) == nil)
        var offset = observations
        offset[3].observedAt = now + 1
        #expect(budget(offset, [prior, now], now + 2) == nil)
    }

    @Test func scarceAndRoomyHoursCanDifferWithoutAssumingWhy() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        var frames: [DecisionEvidence] = []
        for tick in 0...300 {
            let time = now + Double(tick * 300)
            var facts = DecisionEvidence(id: UUID(), time: time, coveredSince: now, active: [], route: [id])
            facts.readings = [18000, 604800].map {
                .init(account: id, seconds: $0, observedAt: time,
                      usedPercent: tick < 288 ? 90 : 30, reset: time + 3600)
            }
            frames.append(facts)
        }
        let busy = TurnActivity(id: TurnID(session: "a", turn: "b"), start: now + 86401, origin: .voluntary)
        let hours = StartExposure.monitored(frames, turns: [busy], calendar: calendar)
        let rates = try #require(StartExposure.rates(hours, before: now + 2 * 86400,
                                                     calendar: calendar, limit: .weekly))
        #expect(rates.low.perHour == 0)
        #expect(rates.other.perHour == 1)
    }

    @Test func aLocalScanTracksHandbackWithoutReservingFutureMessages() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "test.sqlite")
        let log = dir.appending(path: "turn.jsonl")
        let clock = HandClock(now)
        let observer = PredictionEvaluation(file: file, logs: dir, clock: clock.clock)
        var lines = [
            #"{"type":"session_meta","timestamp":"2026-12-01T10:00:00Z","payload":{"source":"cli"}}"#,
            #"{"type":"event_msg","timestamp":"2026-12-01T10:00:00Z","payload":{"type":"task_started","turn_id":"test"}}"#,
            #"{"type":"event_msg","timestamp":"2026-12-01T10:00:00Z","payload":{"type":"user_message"}}"#
        ]
        for count in [1, 0] {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: log)
            try FileManager.default.setAttributes([.modificationDate: clock.now], ofItemAtPath: log.path)
            let report = try await observer.observe(frame(at: clock.now), batch: [], arrived: clock.now)
            let decision = try #require(report?.decision)
            let snapshot = try #require(try EvidenceStore(file: file).snapshot(decision))
            #expect(snapshot.facts.active?.count == count)
            #expect(snapshot.turns.first?.origin == .voluntary)
            lines.append(#"{"type":"event_msg","timestamp":"2026-12-01T10:00:02Z","payload":{"type":"task_complete","turn_id":"test"}}"#)
            clock.advance(300)
        }
    }
    @Test func sleepPreservesCompleteHoursAndALateChargeRemovesOnlyItsHour() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        var frames: [DecisionEvidence] = []
        for day in 0...1 {
            let morning = now + Double(day * 86400)
            for i in 0...12 {
                let t = morning + Double(i * 300)
                var frame = DecisionEvidence(id: UUID(), time: t, coveredSince: morning, active: [], route: [id])
                frame.readings = [18000, 604800].map {
                    .init(account: id, seconds: $0, observedAt: t, usedPercent: day == 0 ? 90 : 30, reset: t + 7200)
                }
                frames.append(frame)
            }
        }
        let pieces = DecisionEvidence.intervals(frames, retainedSince: now - 1)
        #expect(pieces == [now...(now + 3600), (now + 86400)...(now + 90000)])
        let facts = try #require(frames.last)
        let event = UsageEvent(id: "keeper:x", timestamp: now + 60, account: id, model: "gpt", tokens: .init(input: 0, output: 100))
        let turn = TurnActivity(id: TurnID(session: "s", turn: "t"), start: now + 30, origin: .helper)
        let local = LocalRequest(session: "s", turn: turn.id, event: event)
        func hours(_ revisions: [KeeperSnapshot.Revision]) -> [Date] {
            let keeper = KeeperSnapshot(revisions: revisions, asOf: facts.time)
            let snapshot = EvidenceStore.Snapshot(facts: facts, keeper: keeper, requests: [local],
                                                  turns: [turn], retainedSince: now - 1)
            return StartExposure.monitored(frames, turns: [turn], calendar: calendar,
                                           ambiguousCharges: snapshot.ambiguousChargeTimes).map(\.start)
        }
        let original = KeeperSnapshot.Revision(event: event, observedAt: now + 300)
        var changed = event
        changed.tokens.output = 101
        let late = KeeperSnapshot.Revision(event: changed, observedAt: now + 88000)
        #expect(hours([original]) == [now, now + 86400])
        #expect(hours([late]) == [now + 86400])
        #expect(hours([original, late]) == [now + 86400])
    }

    @Test func reconcileOnlyWithinSegmentsOfIndependentWindows() {
        let first = now - 604800
        var readings: [QuotaSample] = []
        var revisions: [KeeperSnapshot.Revision] = []
        for t in [first, now] {
            for i in 0...1 {
                readings.append(QuotaSample(account: id, observedAt: t + Double(i * 60),
                                            window: .init(length: .weekly, usedPercent: i == 0 ? 20 : 30, resetsAt: t + 7200)))
            }
            let event = UsageEvent(id: "keeper:\(t)", timestamp: t + 10, account: id, model: "gpt",
                                   tokens: .init(input: 0, output: 100000))
            revisions.append(.init(event: event, observedAt: t + 20))
        }
        let gap = UsageEvent(id: "keeper:gap", timestamp: now - 3600, account: id, model: "gpt",
                             tokens: .init(input: 0, output: 9000000))
        revisions.append(.init(event: gap, observedAt: now))
        let keeper = KeeperSnapshot(revisions: revisions, asOf: now + 60)
        let pieces = [first...(first + 60), now...(now + 60)]
        #expect(QuotaReconciliation.check(account: id, length: .weekly, samples: readings, keeper: keeper,
                                          historyStart: first, coverage: pieces) == .stable(dollarsPerPoint: 0.1))
        #expect(QuotaReconciliation.check(account: id, length: .weekly, samples: readings, keeper: keeper,
                                          historyStart: first, coverage: [pieces[1]]) == .learning)
    }

    @Test func lateLineIsRetainedByArrivalAndNeverLeaksBack() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "session.jsonl")
        let store = try EvidenceStore(file: dir.appending(path: "test.sqlite"))
        let clock = HandClock(now)
        let first = DecisionEvidence(id: UUID(), time: now)
        try store.capture(first)
        clock.advance(300)
        try fixture("codex", extension: "jsonl").write(to: file)
        try FileManager.default.setAttributes([.modificationDate: clock.now], ofItemAtPath: file.path)
        try store.scanCodex(in: dir, since: now, clock: clock.clock)
        let next = DecisionEvidence(id: UUID(), time: clock.now)
        try store.capture(next)
        #expect(try store.snapshot(first.id)?.requests.isEmpty == true)
        #expect(try store.snapshot(next.id)?.requests.count == 2)
    }
    @Test func wakeCatchesHandbackBeforeSleepWithoutClaimingCoverage() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "test.sqlite")
        let log = dir.appending(path: "run.jsonl")
        let clock = HandClock(now)
        let initial = PredictionEvaluation(file: file, logs: dir, clock: clock.clock)
        var lines = #"{"type":"event_msg","timestamp":"2026-12-01T10:00:00Z","payload":{"type":"task_started","turn_id":"t"}}"# + "\n"
        try Data(lines.utf8).write(to: log)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: log.path)
        _ = try await initial.observe(frame(at: now), batch: [], arrived: now)
        let store = try EvidenceStore(file: file)
        #expect(try store.activeTurns().count == 1)
        lines += #"{"type":"event_msg","timestamp":"2026-12-01T10:00:10Z","payload":{"type":"task_complete","turn_id":"t"}}"# + "\n"
        try Data(lines.utf8).write(to: log)
        try FileManager.default.setAttributes([.modificationDate: now + 10], ofItemAtPath: log.path)
        clock.advance(15)
        _ = try await initial.observe(nil, batch: nil, arrived: clock.now)
        clock.advance(36000)
        let resumed = PredictionEvaluation(file: file, logs: dir, clock: clock.clock)
        let report = try await resumed.observe(frame(at: clock.now), batch: [], arrived: clock.now - 1)
        #expect(try store.activeTurns().isEmpty)
        guard case .missingCoverage = report?.simulated else {
            Issue.record("Time spent scanning was counted as continuous observation")
            return
        }
    }
}
