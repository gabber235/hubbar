import Foundation
import Testing
@testable import HubbarCore

struct ShadowBudgetTests {
    let now = Date(timeIntervalSince1970: 0)
    func at(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
    func call(_ seconds: Double, _ dollars: Double) -> ShadowBudget.Call {
        .init(time: at(seconds), dollars: dollars)
    }
    func account(_ name: String, _ short: Double, _ week: Double) -> [AccountBudget] {
        let id = AccountID(rawValue: name)
        return [
            AccountBudget(id: id, usedPercent: 100 - short, resetsAt: at(60), windowSeconds: 18000, dollarsPerPercent: 1),
            AccountBudget(id: id, usedPercent: 100 - week, resetsAt: at(120), windowSeconds: 604800, dollarsPerPercent: 2)
        ]
    }

    @Test func bothWindowsDebitAndResetIndependently() throws {
        let budget = try #require(ShadowBudget(asOf: now, windows: account("a", 3, 3), credits: 0))
        let short = try #require(budget.play([call(59, 1), call(1, 3)]))
        #expect(short.interrupted == at(59))
        #expect(short.blocked == [.fiveHours])
        let week = try #require(budget.play([call(1, 3), call(60, 3), call(119, 1)]))
        #expect(week.interrupted == at(119))
        #expect(week.blocked == [.weekly])
        let reset = try #require(budget.play([call(1, 3), call(60, 3), call(120, 97), call(18060, 100)]))
        #expect(reset.interrupted == nil)
        #expect(reset.served[AccountID(rawValue: "a")] == 203)
    }

    @Test func fallbackCreditsAndInterruptionAreDistinct() throws {
        let windows = account("a", 2, 1) + account("b", 3, 20)
        let budget = try #require(ShadowBudget(asOf: now, windows: windows, credits: 4))
        let outcome = try #require(budget.play([call(1, 2), call(2, 3), call(3, 4), call(4, 1)]))
        #expect(outcome.firstFallback == at(2))
        #expect(outcome.paid == 4)
        #expect(outcome.interrupted == at(4))
        #expect(outcome.served.values.reduce(0,+) == 5)
        #expect(outcome.blocked == [.fiveHours, .weekly])
        #expect(ShadowBudget(asOf: now, windows: Array(windows.dropLast()), credits: 4) == nil)
        #expect(budget.play([call(-1, 2)]) == nil)
    }

    func examples() -> [StartDecision.Example] {
        (0..<30).map { i in
            let start = Double(-100 * (i + 1))
            return .init(id: TurnID(session: "s", turn: String(i)), start: at(start), end: at(start + 20),
                         arrived: at(start + 30), calls: [call(start + 5, 2), call(start + 15, 3)])
        }
    }

    @Test func replayPairsChoicesAndScoresOnlyObservedStarts() throws {
        let budget = try #require(ShadowBudget(asOf: now, windows: account("a", 7, 100), credits: 0))
        let id = TurnID(session: "s", turn: "running")
        let past = examples()
        let correction = StartDecision.Example(id: past[0].id, start: at(-100), end: at(-80),
                                                arrived: at(1), calls: [call(-90, 99)])
        let model = StartDecision(budget: budget, examples: [correction] + past)
        let choice = model.simulate(active: [id: at(-5)])
        guard case let .paths(paths) = choice else { Issue.record("Expected paired simulations"); return }
        // Already spent the first 2. Running needs 3 more. Starting adds 5.
        #expect(paths.allSatisfy { $0.continuing.interrupted == nil && $0.starting.interrupted == at(15)
            && $0.ignoringWorkers.interrupted == nil })
        let long = model.simulate(active: [id: at(-600)])
        let score = DecisionReplay([
            .init(prediction: choice, observedInterruption: true),
            .init(prediction: choice, observedInterruption: nil),
            .init(prediction: long, observedInterruption: false)
        ])
        #expect(score.total == 3 && score.scored == 1)
        #expect(score.missingOutcome == 1 && score.unsupportedAge == 1 && score.abstained == 1)
        #expect(score.starting.squaredError == 0)
        #expect(score.ignoringWorkers.falseReassurance == 1)
        #expect(score.alwaysSafe.falseReassurance == 1)
    }

    @Test func optionalLaterWorkAndPaidFallback() throws {
        let budget = try #require(ShadowBudget(asOf: now, windows: account("a", 5, 100), credits: 3))
        let model = StartDecision(budget: budget, examples: examples())
        let result = model.simulate(active: [:], later: [call(21, 3)])
        guard case let .paths(paths) = result else { Issue.record("Expected scenarios"); return }
        #expect(paths.allSatisfy { $0.continuing.paid == 0 && $0.starting.paid == 3 && $0.starting.interrupted == nil })
    }

    @Test func startsUseComparableObservedHoursIncludingZeros() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        func hour(_ day: Int, _ left: Double, _ count: Int, _ delay: Double = 3600) -> StartExposure {
            let start = at(-Double(day * 86400))
            return StartExposure(start: start, knownAt: start.addingTimeInterval(delay), shortLeft: left,
                                 weeklyLeft: 90, voluntaryStarts: count)
        }
        let hours = [hour(1, 10, 0), hour(2, 10, 2), hour(3, 80, 4), hour(4, 80, 40), hour(1, 10, 90, 90000)]
        let result = try #require(StartExposure.rates(hours, before: now, calendar: calendar, limit: .fiveHours))
        #expect(result.low.perHour == 1)
        #expect(result.other.perHour == 4)
        let week = try #require(StartExposure.rates(hours, before: now, calendar: calendar, limit: .weekly))
        #expect(week.low.perHour == nil)
    }

    @Test func syncedLimitsUseOnlyKnownChargesAndAbstainAfterDrift() throws {
        let id = AccountID(rawValue: "a")
        let prior = at(-604800)
        let samples = [prior, now].flatMap { time in
            [WindowLength.fiveHours, .weekly].map { length in
                QuotaSample(account: id, observedAt: time, window: QuotaWindow(
                    length: length, usedPercent: 50, resetsAt: time.addingTimeInterval(60)))
            }
        }
        func revision(_ key: String, _ date: Date, _ output: Int, _ arrival: Date) -> KeeperSnapshot.Revision {
            .init(event: UsageEvent(id: "keeper:" + key, timestamp: date, account: id, model: "gpt",
                                    tokens: TokenCounts(input: 0, output: output)), observedAt: arrival)
        }
        let charges = [revision("one", prior, 1_000_000, prior), revision("two", now, 1_000_000, now)]
        func budget(_ correction: Date, _ readings: [QuotaSample]) -> ShadowBudget? {
            let keeper = KeeperSnapshot(revisions: charges + [revision("two", now, 3_000_000, correction)], asOf: now)
            return ShadowBudget(route: [id], credits: 0, readings: readings, keeper: keeper, historyStart: at(-2_000_000))
        }
        let original = try #require(budget(at(1), samples))
        #expect(original.play([call(1, 10), call(2, 1)])?.interrupted == at(2))
        #expect(budget(now, samples) == nil)
        #expect(budget(at(1), Array(samples.dropLast())) == nil)
    }

    @Test func lateHistoryCannotRescueAnUnsupportedDecision() throws {
        let budget = try #require(ShadowBudget(asOf: now, windows: account("a", 7, 100), credits: 0))
        var past = examples()
        let last = past.removeLast()
        past.append(.init(id: last.id, start: last.start, end: last.end, arrived: at(1), calls: last.calls))
        let prediction = StartDecision(budget: budget, examples: past).simulate(active: [:])
        guard case .insufficientHistory = prediction else { Issue.record("Used a late record"); return }
    }

    @Test func fractionalCreditsExhaustExactlyWithoutFundingAnotherCall() throws {
        let budget = try #require(ShadowBudget(asOf: now, windows: account("a", 0, 0), credits: 0.30))
        let exact = try #require(budget.play([call(1, 0.10), call(2, 0.20)]))
        #expect(exact.interrupted == nil)
        #expect(exact.paid == 0.30)
        let extra = try #require(budget.play([call(1, 0.10), call(2, 0.20), call(3, 1e-14)]))
        #expect(extra.interrupted == at(3))
        #expect(extra.paid <= 0.30)
    }

    @Test func realOverrunLeavesTheLastCallUnpaid() throws {
        let budget = try #require(ShadowBudget(asOf: now, windows: account("a", 0, 0), credits: 0.30))
        let result = try #require(budget.play([call(1, 0.10), call(2, 0.200001)]))
        #expect(result.interrupted == at(2))
        #expect(result.paid == 0.10)
    }

    @Test func aTinyChargeStillRequiresRoom() throws {
        let budget = try #require(ShadowBudget(asOf: now, windows: account("a", 0, 0), credits: 0))
        let result = try #require(budget.play([call(1, 1e-14)]))
        #expect(result.interrupted == at(1))
        #expect(result.served.isEmpty)
        #expect(result.paid == 0)
    }

    @Test func fractionalSubscriptionRoomIsSpentBeforeCredits() throws {
        for windows in [account("a", 0.1, 100), account("a", 100, 0.05)] {
            let budget = try #require(ShadowBudget(asOf: now, windows: windows, credits: 1))
            let exact = try #require(budget.play([call(1, 0.10)]))
            #expect(exact.paid == 0)
            #expect(exact.served[AccountID(rawValue: "a")] == 0.10)
            let split = try #require(budget.play([call(1, 0.07), call(2, 0.03), call(3, 0.01)]))
            #expect(split.paid == 0.01)
            let over = try #require(budget.play([call(1, 0.100001)]))
            #expect(over.served.isEmpty)
            #expect(over.paid == 0.100001)
        }
    }
}
