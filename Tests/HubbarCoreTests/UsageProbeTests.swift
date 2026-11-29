import Foundation
import Testing
@testable import HubbarCore

struct UsageProbeTests {
    let api = HubAPI(baseURL: URL(string: "https://hub.test")!, managementKey: "secret-key")
    let claude = AccountID(rawValue: "aaaa1111bbbb2222")

    @Test func claudeProbeAsksTheHubToCallAnthropicWithTheAccountToken() throws {
        let probe = try #require(UsageProbe.for(.claude))
        let request = api.usageRequest(probe, account: claude)

        #expect(request.url?.absoluteString == "https://hub.test/v0/management/api-call")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-key")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")

        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["auth_index"] as? String == "aaaa1111bbbb2222")
        #expect(json["method"] as? String == "GET")
        #expect(json["url"] as? String == "https://api.anthropic.com/api/oauth/usage")
        let header = try #require(json["header"] as? [String: String])
        #expect(header["Authorization"] == "Bearer $TOKEN$")
        #expect(header["anthropic-beta"] == "oauth-2025-04-20")
    }

    @Test func claudeWeeklyWindowWithoutFiveHourWindow() throws {
        let windows = try api.decodeUsage(.for(.claude)!, data: fixture("claude-usage"), response: httpResponse(200)).windows
        #expect(windows == [
            QuotaWindow(length: .weekly, usedPercent: 16, resetsAt: date("2026-12-02T16:00:00.289412Z")),
        ])
    }

    @Test func claudeIdleFiveHourWindowHasNoReset() throws {
        let windows = try api.decodeUsage(.for(.claude)!, data: fixture("claude-usage-idle-5h"), response: httpResponse(200)).windows
        #expect(windows == [
            QuotaWindow(length: .fiveHours, usedPercent: 0, resetsAt: nil),
            QuotaWindow(length: .weekly, usedPercent: 3, resetsAt: date("2026-12-04T04:00:00.033439Z")),
        ])
    }

    @Test func codexWindowLengthComesFromTheResponse() throws {
        let windows = try api.decodeUsage(.for(.codex)!, data: fixture("codex-usage"), response: httpResponse(200)).windows
        #expect(windows == [
            QuotaWindow(length: .seconds(2_592_000), usedPercent: 4, resetsAt: Date(timeIntervalSince1970: 1_798_155_264)),
        ])
    }

    @Test func codexUsageNamesThePlan() throws {
        #expect(try api.decodeUsage(.for(.codex)!, data: fixture("codex-usage"), response: httpResponse(200)).plan == "Free")
    }

    @Test func claudeAsksItsProfileForThePlan() throws {
        let probe = try #require(UsageProbe.for(.claude))
        let request = try #require(api.planRequest(probe, account: claude))
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["url"] as? String == "https://api.anthropic.com/api/oauth/profile")
        #expect(try api.decodePlan(probe, data: fixture("claude-profile"), response: httpResponse(200)) == "Max 20x")
        #expect(api.planRequest(.for(.codex)!, account: claude) == nil)
    }

    @Test func claudePlanWithoutASizeComesFromItsType() throws {
        let body = #"{"organization":{"organization_type":"claude_pro","rate_limit_tier":"default_claude_ai"}}"#
        #expect(try UsageProbe.for(.claude)!.parsePlan(Data(body.utf8)) == "Pro")
    }

    @Test func providerRefusalCarriesItsStatus() {
        #expect(throws: HubError.upstream(status: 401)) {
            try api.decodeUsage(.for(.claude)!, data: fixture("usage-upstream-401"), response: httpResponse(200))
        }
    }

    @Test func providersWithoutAKnownUsageEndpointHaveNoProbe() {
        #expect(UsageProbe.for(.other("gemini")) == nil)
    }

    @Test func windowLengthsNameTheCommonCases() {
        #expect(WindowLength.seconds(18_000) == .fiveHours)
        #expect(WindowLength.seconds(604_800) == .weekly)
        #expect(WindowLength.weekly.duration == .seconds(604_800))
    }
}
