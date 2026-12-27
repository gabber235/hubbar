import Foundation
import Testing
@testable import HubbarCore

/// Every limit a provider's answer holds is read, and one field hubbar does not expect never takes
/// the others with it. All answers are invented.
struct LimitDecodingTests {
    let api = HubAPI(baseURL: URL(string: "https://hub.test")!, managementKey: "secret-key")
    let week = date("2026-12-04T04:00:00Z")
    let soon = date("2026-11-28T10:00:00Z")

    func usage(_ provider: Provider, _ body: String) throws -> AccountUsage {
        let answer = try JSONSerialization.data(withJSONObject: ["status_code": 200, "body": body])
        return try api.decodeUsage(#require(.for(provider)), data: answer, response: httpResponse(200))
    }

    func epoch(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }

    @Test func claudeHasBothLimits() throws {
        let usage = try usage(.claude, #"{"five_hour":{"utilization":100,"resets_at":"2026-11-28T10:00:00Z"},"seven_day":{"utilization":41,"resets_at":"2026-12-04T04:00:00Z"}}"#)
        #expect(usage.windows == [
            QuotaWindow(length: .fiveHours, usedPercent: 100, resetsAt: soon),
            QuotaWindow(length: .weekly, usedPercent: 41, resetsAt: week),
        ])
        #expect(usage.savedResets == nil)
    }

    @Test func claudeWithoutAFiveHourLimitHasNone() throws {
        let usage = try usage(.claude, #"{"five_hour":null,"seven_day":{"utilization":41,"resets_at":null}}"#)
        #expect(usage.windows == [QuotaWindow(length: .weekly, usedPercent: 41, resetsAt: nil)])
    }

    @Test func claudeLimitsOnOneModelAreTheirOwn() throws {
        let usage = try usage(.claude, """
        {"seven_day":{"utilization":41,"resets_at":"2026-12-04T04:00:00Z"},"seven_day_opus":{"utilization":63,"resets_at":"2026-12-04T04:00:00Z"},"seven_day_sonnet":null,
         "limits":[
          {"kind":"session","group":"session","percent":7,"resets_at":"2026-11-28T10:00:00Z","scope":null},
          {"kind":"weekly_all","group":"weekly","percent":41,"resets_at":"2026-12-04T04:00:00Z"},
          {"kind":"weekly_scoped","group":"weekly","percent":63,"scope":{"model":{"display_name":"Claude Opus 5"}}},
          {"kind":"weekly_scoped","group":"weekly","percent":12,"scope":{"model":{"display_name":"Haiku"}}},
          {"kind":"weekly_scoped","group":"weekly","percent":99,"scope":{"model":null}},
          "something new"]}
        """)
        #expect(usage.windows == [
            QuotaWindow(length: .fiveHours, usedPercent: 7, resetsAt: soon),
            QuotaWindow(length: .weekly, usedPercent: 41, resetsAt: week),
            QuotaWindow(length: .weekly, scope: .only("Haiku"), usedPercent: 12, resetsAt: nil),
            QuotaWindow(length: .weekly, scope: .only("Opus"), usedPercent: 63, resetsAt: week),
        ])
    }

    @Test func codexHasBothLimits() throws {
        let usage = try usage(.codex, #"{"plan_type":"plus","rate_limit":{"primary_window":{"used_percent":55,"limit_window_seconds":18000,"reset_at":\#(epoch(soon))},"secondary_window":{"used_percent":20,"limit_window_seconds":604800,"reset_at":\#(epoch(week))}}}"#)
        #expect(usage.windows == [
            QuotaWindow(length: .fiveHours, usedPercent: 55, resetsAt: soon),
            QuotaWindow(length: .weekly, usedPercent: 20, resetsAt: week),
        ])
        #expect(usage.plan == "Plus")
    }

    @Test func codexWithOnlyAWeeklyLimitHasOnlyThat() throws {
        let usage = try usage(.codex, #"{"plan_type":"pro","rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":604800,"reset_at":\#(epoch(week))},"secondary_window":null}}"#)
        #expect(usage.windows == [QuotaWindow(length: .weekly, usedPercent: 20, resetsAt: week)])
    }

    @Test(arguments: [
        (#"{"has_credits":true,"unlimited":false,"balance":"350.5"}"#, SpareCredits(balance: 350.5)),
        (#"{"has_credits":true,"unlimited":true,"balance":null}"#, SpareCredits(balance: nil)),
        (#"{"has_credits":false,"unlimited":false,"balance":"0"}"#, nil),
        ("null", nil),
        ("7", nil),
    ]) func codexCredits(json: String, credits: SpareCredits?) throws {
        let usage = try usage(.codex, #"{"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":604800}},"credits":\#(json)}"#)
        #expect(usage.credits == credits)
        #expect(usage.windows.count == 1)
    }

    @Test func codexExtraLimitsAndSavedResets() throws {
        let usage = try usage(.codex, """
        {"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":604800}},
         "additional_rate_limits":[
          {"limit_name":"Codex Mini","metered_feature":"codex_mini","rate_limit":{"primary_window":{"used_percent":90,"limit_window_seconds":604800}}},
          {"limit_name":null,"metered_feature":"codex_review","rate_limit":{"primary_window":{"used_percent":3,"limit_window_seconds":18000}}},
          {"limit_name":"Empty","rate_limit":null}, 7],
         "rate_limit_reset_credits":{"available_count":2}}
        """)
        #expect(usage.windows.map(\.kind.label) == ["5-hour codex_review", "Weekly", "Weekly Codex Mini"])
        #expect(mainWindow(usage.windows)?.usedPercent == 20)
        #expect(usage.savedResets == SavedResets(count: 2))
    }

    /// The percent is rounded; the provider's own word that a limit is reached counts.
    @Test func aReachedCodexLimitIsFull() throws {
        let usage = try usage(.codex, #"{"rate_limit":{"allowed":false,"limit_reached":true,"primary_window":{"used_percent":99,"limit_window_seconds":18000},"secondary_window":{"used_percent":20,"limit_window_seconds":604800}}}"#)
        #expect(usage.windows.map(\.usedPercent) == [100, 20])
    }

    @Test func oddOrMissingFieldsLeaveTheRest() throws {
        let codex = try usage(.codex, #"{"plan_type":7,"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":604800,"reset_at":"later"},"secondary_window":{"used_percent":5}},"additional_rate_limits":{},"rate_limit_reset_credits":{"available_count":"many"}}"#)
        #expect(codex == AccountUsage(windows: [QuotaWindow(length: .weekly, usedPercent: 20, resetsAt: nil)]))
        let claude = try usage(.claude, #"{"five_hour":{"resets_at":null},"seven_day":{"utilization":41,"resets_at":"soon"},"limits":null}"#)
        #expect(claude.windows == [QuotaWindow(length: .weekly, usedPercent: 41, resetsAt: nil)])
        #expect(try usage(.codex, "{}") == AccountUsage(windows: []))
        #expect(throws: HubError.self) { try usage(.claude, "not json") }
    }

    @Test func savedResetsAreAskedThroughTheHubLikeUsage() throws {
        let codex = try #require(UsageProbe.for(.codex)), id = AccountID(rawValue: "aaaa")
        let request = try #require(api.savedResetsRequest(codex, account: id))
        let asked = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: asked) as? [String: Any])
        #expect(json["method"] as? String == "GET")
        #expect(json["url"] as? String == "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")
        #expect(json["header"] as? [String: String] == ["Authorization": "Bearer $TOKEN$"])
        #expect(try api.savedResetsRequest(#require(.for(.claude)), account: id) == nil)
    }

    @Test func theFirstResetThatCanStillBeSpentSaysWhenTheyExpire() throws {
        let body = """
        {"available_count":3,"credits":[
         {"status":"redeemed","expires_at":"2026-11-29T00:00:00Z"},
         {"status":"available","expires_at":"2026-11-01T00:00:00Z"},
         {"status":"available","expires_at":"2026-12-20T00:00:00Z"},
         {"status":"available","expires_at":"2026-12-09T00:00:00Z"},
         {"status":"available","expires_at":null}, {}]}
        """
        let probe = try #require(UsageProbe.for(.codex))
        #expect(try probe.parseSoonestExpiry(Data(body.utf8), now: soon) == date("2026-12-09T00:00:00Z"))
        #expect(try probe.parseSoonestExpiry(Data("{}".utf8), now: soon) == nil)
    }
}
