import Foundation
import Testing
@testable import HubbarCore

struct QuotaReconciliationTests {
    @Test func aChangeInRateWithholdsConversionUntilTwoWindowsAgree() {
        let account = AccountID(rawValue: "a")
        let start = Date(timeIntervalSince1970: 0)
        let times = (0..<4).map { start.addingTimeInterval(Double($0 * 18000 + 3600)) }
        let samples = times.enumerated().map { index, time in
            QuotaSample(account: account, observedAt: time, window: QuotaWindow(
                length: .fiveHours, usedPercent: index < 2 ? 20 : 40, resetsAt: time.addingTimeInterval(14400)))
        }
        let charges = times.enumerated().map { index, time in
            UsageEvent(id: "keeper:\(index)", timestamp: time, account: account, model: "gpt",
                       tokens: TokenCounts(input: 0, output: 1_000_000))
        }
        func check(_ i: Int, _ length: WindowLength = .fiveHours) -> QuotaReconciliation {
            let revisions = charges.map { KeeperSnapshot.Revision(event: $0, observedAt: $0.timestamp) }
            let keeper = KeeperSnapshot(revisions: revisions + revisions, asOf: times[i])
            return .check(account: account, length: length, samples: samples, keeper: keeper, historyStart: start)
        }
        #expect(check(0) == .learning)
        #expect(check(1) == .stable(dollarsPerPoint: 0.5))
        #expect(check(2) == .inconsistent)
        #expect(check(3) == .stable(dollarsPerPoint: 0.25))
        #expect(check(3, .weekly) == .learning)
    }

    @Test func correctionMovesOneChargeOnlyAfterArrival() {
        let start = Date(timeIntervalSince1970: 0)
        let a = AccountID(rawValue: "a"), b = AccountID(rawValue: "b")
        let first = start.addingTimeInterval(3600), second = first.addingTimeInterval(18000)
        let samples = [first, second].map { time in
            QuotaSample(account: a, observedAt: time, window: QuotaWindow(
                length: .fiveHours, usedPercent: 20, resetsAt: time.addingTimeInterval(14400)))
        }
        let charge = UsageEvent(id: "keeper:1", timestamp: first, account: a, model: "gpt",
                                tokens: TokenCounts(input: 0, output: 1_000_000))
        var original = charge
        original.id = "keeper:2"
        original.timestamp = second
        var corrected = original
        corrected.account = b
        corrected.timestamp = second.addingTimeInterval(-5)
        corrected.tokens.output *= 2
        let later = second.addingTimeInterval(10)
        let revisions: [KeeperSnapshot.Revision] = [
            .init(event: corrected, observedAt: later), .init(event: charge, observedAt: first),
            .init(event: original, observedAt: second)
        ]
        let before = KeeperSnapshot(revisions: revisions, asOf: second)
        let after = KeeperSnapshot(revisions: revisions, asOf: later)
        #expect(QuotaReconciliation.check(account: a, length: .fiveHours, samples: samples,
                                          keeper: before, historyStart: start) == .stable(dollarsPerPoint: 0.5))
        #expect(QuotaReconciliation.check(account: a, length: .fiveHours, samples: samples,
                                          keeper: after, historyStart: start) == .inconsistent)
        let request = LocalRequest(session: "s", turn: nil, event: corrected)
        #expect(RequestAttribution(requests: [request], keeper: before).byRequest.isEmpty)
        let result = RequestAttribution(requests: [request], keeper: after)
        #expect(result.byRequest[original.id]?.account == b)
        #expect(result.unmatchedSpend == charge.dollars)
    }
}
