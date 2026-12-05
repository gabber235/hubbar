import Foundation
import Testing
@testable import HubbarCore

struct QuotaBookkeeperTests {
    let account = AccountID(rawValue: "antigravity:gemini-models")
    let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    func sample(_ at: String, used: Double, resets: String?, length: WindowLength = .weekly) -> QuotaSample {
        QuotaSample(
            account: account,
            observedAt: date(at),
            window: QuotaWindow(length: length, usedPercent: used, resetsAt: resets.map(date))
        )
    }

    @Test func recordsOnChangeResetOrHeartbeatOnly() throws {
        let store = try HistoryStore(file: nil)
        let first = sample("2026-11-10T10:00:00Z", used: 5.0, resets: "2026-11-17T00:00:00Z")
        let sameSoon = sample("2026-11-10T10:02:00Z", used: 5.0, resets: "2026-11-17T00:00:00Z")
        let changed = sample("2026-11-10T10:04:00Z", used: 5.4, resets: "2026-11-17T00:00:00Z")
        let heartbeat = sample("2026-11-10T10:20:00Z", used: 5.4, resets: "2026-11-17T00:00:00Z")
        let reset = sample("2026-11-10T10:22:00Z", used: 5.4, resets: "2026-11-24T00:00:00Z")

        #expect(try store.recordIfChanged([first]) == 1)
        #expect(try store.recordIfChanged([sameSoon]) == 0)
        #expect(try store.recordIfChanged([changed]) == 1)
        #expect(try store.recordIfChanged([heartbeat]) == 1)
        #expect(try store.recordIfChanged([reset]) == 1)
        #expect(try store.quotaSamples(account: account).count == 4)
        #expect(try store.firstQuotaSampleDate(account: account) == date("2026-11-10T10:00:00Z"))
    }

    @Test func splitsDeltasProportionallyAcrossHoursAndHandlesResets() {
        let samples = [
            // Window starts idle (nil reset) -> first use at 09:30 with windowStart 09:00.
            sample("2026-11-10T08:00:00Z", used: 0, resets: nil),
            sample("2026-11-10T09:30:00Z", used: 2, resets: "2026-11-17T09:00:00Z"),
            // Steady 6% rise across 09:30..11:30 (2 hours: 0.5h in 09:00, 1.0h in 10:00, 0.5h in 11:00 -> 1.5%, 3%, 1.5%).
            sample("2026-11-10T11:30:00Z", used: 8, resets: "2026-11-17T09:00:00Z"),
            // Reset occurs on 17 Nov at 09:00; next reading at 10:00 shows 4% in the new window (09:00..10:00).
            sample("2026-11-17T10:00:00Z", used: 4, resets: "2026-11-24T09:00:00Z"),
        ]

        let hourly = QuotaBookkeeper.hourlyPercentDeltas(
            samples: samples,
            windowLength: .weekly,
            from: date("2026-11-10T00:00:00Z"),
            to: date("2026-11-18T00:00:00Z"),
            calendar: utc
        )

        #expect(abs((hourly[date("2026-11-10T09:00:00Z")] ?? 0) - 3.5) < 1e-6)
        #expect(abs((hourly[date("2026-11-10T10:00:00Z")] ?? 0) - 3.0) < 1e-6)
        #expect(abs((hourly[date("2026-11-10T11:00:00Z")] ?? 0) - 1.5) < 1e-6)
        #expect(abs((hourly[date("2026-11-17T09:00:00Z")] ?? 0) - 4.0) < 1e-6)

        let total10th = QuotaBookkeeper.percentConsumed(
            samples: samples,
            windowLength: .weekly,
            from: date("2026-11-10T00:00:00Z"),
            to: date("2026-11-11T00:00:00Z")
        )
        #expect(abs(total10th - 8.0) < 1e-6)
    }

    @Test func ignoresDownwardRoundingJitterWithinSameWindow() {
        let samples = [
            sample("2026-11-10T10:00:00Z", used: 50.01, resets: "2026-11-17T09:00:00Z"),
            sample("2026-11-10T10:05:00Z", used: 50.00, resets: "2026-11-17T09:00:00Z"),
            sample("2026-11-10T10:10:00Z", used: 51.00, resets: "2026-11-17T09:00:00Z"),
        ]
        let consumed = QuotaBookkeeper.percentConsumed(
            samples: samples,
            windowLength: .weekly,
            from: date("2026-11-10T00:00:00Z"),
            to: date("2026-11-11T00:00:00Z")
        )
        #expect(abs(consumed - 1.0) < 1e-6)
    }
}
