import Foundation
import Testing
@testable import HubbarCore

struct CalibrationTests {
    let a = AccountID(rawValue: "a")
    let historyStart = date("2026-11-01T00:00:00Z")

    func weekly(_ observed: String, _ percent: Double, resets: String) -> QuotaSample {
        QuotaSample(account: a, observedAt: date(observed), window: QuotaWindow(length: .weekly, usedPercent: percent, resetsAt: date(resets)))
    }

    /// One dollar for every hour since the start of November.
    func hourlyDollar(_ from: Date, _ to: Date) -> Double {
        to.timeIntervalSince(from) / 3600
    }

    @Test func comparesSpendSinceTheWindowStartedWithTheReportedPercent() {
        // The window began on 21 Nov; two days later 48 dollars were spent and it reads 24%.
        let samples = [weekly("2026-11-23T00:00:00Z", 24, resets: "2026-11-28T00:00:00Z")]
        #expect(Calibration.dollarsPerPercent(samples: samples, historyStart: historyStart, spent: hourlyDollar) == 2)
    }

    @Test func usesTheLatestReadingOfEachWindowAndPoolsWindows() {
        let samples = [
            weekly("2026-11-22T00:00:00Z", 30, resets: "2026-11-28T00:00:00Z"),
            weekly("2026-11-23T00:00:00Z", 24, resets: "2026-11-28T00:00:30Z"), // same window, reset rounded differently
            weekly("2026-11-16T00:00:00Z", 12, resets: "2026-11-21T00:00:00Z"),
        ]
        // Windows: 48 dollars at 24% and 48 dollars at 12%: 96 / 36.
        let estimate = Calibration.dollarsPerPercent(samples: samples, historyStart: historyStart, spent: hourlyDollar)
        #expect(abs(estimate! - 96.0 / 36.0) < 0.01)
    }

    @Test func skipsWindowsTheHistoryDoesNotFullyCover() {
        let samples = [weekly("2026-11-02T00:00:00Z", 50, resets: "2026-11-05T00:00:00Z")]
        #expect(Calibration.dollarsPerPercent(samples: samples, historyStart: historyStart, spent: hourlyDollar) == nil)
    }

    @Test func ignoresReadingsTooSmallToTrust() {
        let samples = [weekly("2026-11-21T01:00:00Z", 1, resets: "2026-11-28T00:00:00Z")]
        #expect(Calibration.dollarsPerPercent(samples: samples, historyStart: historyStart, spent: hourlyDollar) == nil)
    }
}

struct CalibrationPartialWindowTests {
    let a = AccountID(rawValue: "a")
    let historyStart = date("2026-11-20T00:00:00Z")

    func weekly(_ observed: String, _ percent: Double) -> QuotaSample {
        QuotaSample(account: a, observedAt: date(observed), window: QuotaWindow(length: .weekly, usedPercent: percent, resetsAt: date("2026-11-22T00:00:00Z")))
    }

    func hourlyDollar(_ from: Date, _ to: Date) -> Double {
        to.timeIntervalSince(from) / 3600
    }

    @Test func learnsFromTheRiseSinceTheFirstReadingWhenTheStartIsNotCovered() {
        // The window began 15 Nov, before the history; between the two readings 24 dollars rose 12%.
        let samples = [weekly("2026-11-20T06:00:00Z", 30), weekly("2026-11-21T06:00:00Z", 42)]
        #expect(Calibration.dollarsPerPercent(samples: samples, historyStart: historyStart, spent: hourlyDollar) == 2)
    }

    @Test func unseenUseIsTheRiseTheSeenSpendDoesNotExplain() {
        // 24 hours, 12% rise, 2 dollars per percent: 24 dollars expected. Half was seen.
        let samples = [weekly("2026-11-20T06:00:00Z", 30), weekly("2026-11-21T06:00:00Z", 42)]
        let unseen = Calibration.unseenPerHour(samples: samples, historyStart: historyStart, dollarsPerPercent: 2) { from, to in
            to.timeIntervalSince(from) / 3600 / 2
        }
        #expect(unseen == 0.5)
    }

    @Test func noUnseenUseWhenTheHubSawItAll() {
        let samples = [weekly("2026-11-20T06:00:00Z", 30), weekly("2026-11-21T06:00:00Z", 42)]
        #expect(Calibration.unseenPerHour(samples: samples, historyStart: historyStart, dollarsPerPercent: 2, spent: hourlyDollar) == 0)
    }
}
