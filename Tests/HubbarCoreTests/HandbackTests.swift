import Foundation
import Testing
@testable import HubbarCore

struct HandbackTests {
    private func time(_ seconds: Int) -> Date { Date(timeIntervalSince1970: Double(seconds)) }

    private struct Fixture {
        var turns: [TurnActivity] = []
        var requests: [LocalRequest] = []

        mutating func add(_ start: Int, _ end: Int?, _ calls: [(Int, Int)], ending: TurnActivity.Ending = .completed) {
            let id = TurnID(session: "s", turn: String(turns.count))
            turns.append(TurnActivity(id: id, start: Date(timeIntervalSince1970: Double(start)),
                                      end: end.map { Date(timeIntervalSince1970: Double($0)) },
                                      ending: end == nil ? nil : ending))
            for (second, dollars) in calls {
                let event = UsageEvent(id: String(requests.count), timestamp: Date(timeIntervalSince1970: Double(second)),
                                       account: nil, model: "gpt", tokens: TokenCounts(input: 0, output: dollars * 100_000))
                requests.append(LocalRequest(session: "s", turn: id, event: event))
            }
        }

        var model: Handback { Handback(turns: turns, requests: requests) }
    }

    private func history(_ count: Int) -> Fixture {
        var fixture = Fixture()
        for i in 1...count {
            let start = -20 * i
            fixture.add(start, start + 10, [(start + 1, 2), (start + 9, 4)])
        }
        return fixture
    }

    @Test func simultaneousWorkersFinishIndependently() throws {
        var fixture = history(30)
        fixture.add(0, 10, [(1, 6), (9, 4)])
        fixture.add(4, 8, [(7, 4)])
        let scores = fixture.model.replay(at: [time(6), time(8), time(10)])
        #expect(scores.count == 2)
        let estimate = try #require(scores.first?.estimate)
        #expect(estimate.workers == 2)
        #expect(estimate.median == 8)
        #expect(estimate.upper80 == 8)
        #expect(estimate.unconditional == 12)
        #expect(estimate.recentMinute == 6)
        #expect(scores.map(\.actual) == [8, 4])
    }

    @Test func cutoffExcludesFinishedAndFutureWorkersAndAlreadyObservedCalls() throws {
        var fixture = history(30)
        fixture.add(0, 10, [(3, 4), (6, 5), (9, 6)])
        fixture.add(0, 6, [(6, 7)])
        fixture.add(7, 9, [(8, 5)])
        let score = try #require(fixture.model.replay(at: [time(6)]).first)
        #expect(score.actual == 6)
        #expect(score.estimate?.workers == 1)
        #expect(score.estimate?.recentMinute == 9)
        #expect(score.estimate?.median == 4)
    }

    @Test func futureCompletionsAndCancellationsCannotFillThinHistory() throws {
        var fixture = history(29)
        fixture.add(-15, -1, [(-4, 50)], ending: .cancelled)
        fixture.add(0, 20, [(18, 8)])
        fixture.add(30, 50, [(45, 50)])
        #expect(fixture.model.estimate(at: time(6)) == nil)
        #expect(fixture.model.estimate(at: time(36))?.median == 4)
        #expect(fixture.model.estimate(at: time(45)) == nil)
    }

    @Test func quietOrInterruptedWorkersDoNotInventGroundTruth() throws {
        var fixture = history(30)
        fixture.add(0, nil, [])
        let score = try #require(fixture.model.replay(at: [time(6)]).first)
        #expect(score.actual == nil)
        #expect(score.estimate?.median == 4)
    }

    @Test func baselinesUseTheSameScorableCheckpoints() {
        var fixture = history(30)
        fixture.add(0, 20, [(4, 3), (17, 7)])
        fixture.add(25, nil, [])
        let scores = fixture.model.replay(at: [time(5), time(15), time(26)])
        let metrics = Handback.Metrics(scores)
        #expect(metrics.checkpoints == 3)
        #expect(metrics.unknownOutcome == 1)
        #expect(metrics.scored == 1)
        #expect(metrics.medianForecastMAE == 3)
        #expect(metrics.unconditionalMAE == 1)
        #expect(metrics.recentMinuteMAE == 4)
        #expect(metrics.zeroMAE == 7)
        #expect(metrics.coverage80 == 0)
        #expect(Handback.Metrics([]).coverage80 == nil)
    }
}
