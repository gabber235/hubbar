import Foundation
import Testing
@testable import HubbarCore

struct HistoryStoreTests {
    let store = try! HistoryStore(file: nil)
    let a = AccountID(rawValue: "a")

    func event(_ id: String, _ iso: String, account: AccountID?, model: String = "claude-opus-5-5", output: Int = 1_000_000) -> UsageEvent {
        UsageEvent(id: id, timestamp: date(iso), account: account, model: model, tokens: TokenCounts(output: output))
    }

    @Test func insertingTheSameEventTwiceKeepsOne() throws {
        let one = event("keeper:1", "2026-11-28T08:00:00Z", account: a)
        #expect(try store.insert([one]) == 1)
        #expect(try store.insert([one, event("keeper:2", "2026-11-28T09:00:00Z", account: a)]) == 1)
        #expect(try store.events(from: date("2026-11-28T00:00:00Z"), to: date("2026-11-29T00:00:00Z")).map(\.id) == ["keeper:1", "keeper:2"])
    }

    @Test func eventsRoundTrip() throws {
        let original = UsageEvent(id: "codex:s:5", timestamp: date("2026-11-28T08:00:00.25Z"), account: nil, model: "gpt-6.1-sol", tokens: TokenCounts(input: 1, output: 2, cacheRead: 3, cacheWrite: 4))
        try store.insert([original])
        #expect(try store.events(from: .distantPast, to: .distantFuture) == [original])
    }

    @Test func spanCoversOneSource() throws {
        try store.insert([
            event("keeper:1", "2026-11-27T03:00:00Z", account: a),
            event("keeper:2", "2026-11-28T04:00:00Z", account: a),
            event("claude-code:m", "2026-10-01T00:00:00Z", account: nil),
        ])
        #expect(try store.span(of: "keeper:") == date("2026-11-27T03:00:00Z") ... date("2026-11-28T04:00:00Z"))
        #expect(try store.span(of: "codex:") == nil)
    }

    @Test func hourlyAddsListPricesPerHourAndAccount() throws {
        try store.insert([
            event("keeper:1", "2026-11-28T08:05:00Z", account: a),
            event("keeper:2", "2026-11-28T08:55:00Z", account: a, model: "claude-sonnet-5-5"),
            event("keeper:3", "2026-11-28T09:10:00Z", account: a),
            event("claude-code:m", "2026-11-28T08:30:00Z", account: nil),
        ])
        let hours = try store.hourly(from: date("2026-11-28T00:00:00Z"), to: date("2026-11-29T00:00:00Z"))
        #expect(hours == [
            HourUsage(hour: date("2026-11-28T08:00:00Z"), account: nil, provider: .claude, dollars: 20),
            HourUsage(hour: date("2026-11-28T08:00:00Z"), account: a, provider: .claude, dollars: 30),
            HourUsage(hour: date("2026-11-28T09:00:00Z"), account: a, provider: .claude, dollars: 20),
        ])
    }

    @Test func dollarsAddsOneAccountsSpendBetweenTwoMoments() throws {
        try store.insert([
            event("keeper:1", "2026-11-28T08:05:00Z", account: a),
            event("keeper:2", "2026-11-28T08:55:00Z", account: a, model: "claude-sonnet-5-5"),
            event("keeper:3", "2026-11-28T09:10:00Z", account: AccountID(rawValue: "b")),
            event("keeper:4", "2026-11-28T10:00:00Z", account: a),
        ])
        #expect(try store.dollars(account: a, from: date("2026-11-28T08:00:00Z"), to: date("2026-11-28T10:00:00Z")) == 30)
    }

    @Test func quotaSamplesRoundTripPerAccount() throws {
        let sample = QuotaSample(account: a, observedAt: date("2026-11-28T08:00:00Z"), window: QuotaWindow(length: .weekly, usedPercent: 12, resetsAt: date("2026-12-01T00:00:00Z")))
        let other = QuotaSample(account: AccountID(rawValue: "b"), observedAt: date("2026-11-28T08:00:00Z"), window: QuotaWindow(length: .fiveHours, usedPercent: 3, resetsAt: nil))
        try store.record([sample, other])
        #expect(try store.quotaSamples(account: a) == [sample])
    }

    @Test func lastKnownWindowsKeepTheLatestOpenReadingPerLength() throws {
        let week = date("2026-12-01T00:00:00Z")
        try store.record([
            QuotaSample(account: a, observedAt: date("2026-11-28T07:00:00Z"), window: QuotaWindow(length: .weekly, usedPercent: 10, resetsAt: week)),
            QuotaSample(account: a, observedAt: date("2026-11-28T08:00:00Z"), window: QuotaWindow(length: .weekly, usedPercent: 12, resetsAt: week)),
            QuotaSample(account: a, observedAt: date("2026-11-28T03:00:00Z"), window: QuotaWindow(length: .fiveHours, usedPercent: 90, resetsAt: date("2026-11-28T06:00:00Z"))),
        ])
        #expect(try store.lastKnownWindows(account: a, now: date("2026-11-28T09:00:00Z")) == [QuotaWindow(length: .weekly, usedPercent: 12, resetsAt: week)])
    }

    @Test func metaRemembersValues() throws {
        #expect(try store.meta("k") == nil)
        try store.setMeta("k", "v")
        #expect(try store.meta("k") == "v")
    }
}
