import Foundation
import Testing
@testable import HubbarCore

struct UsageKeeperAPITests {
    let api = UsageKeeperAPI(baseURL: URL(string: "https://keeper.test")!)

    @Test func loginPostsThePasswordWithTheRequestHeader() throws {
        let request = api.loginRequest(password: "hunter2")
        #expect(request.url?.absoluteString == "https://keeper.test/api/v1/auth/login")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "X-CPA-Usage-Keeper-Request") == "fetch")
        let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
        #expect(body == ["password": "hunter2"])
    }

    @Test func loginReturnsTheSessionCookie() throws {
        let response = HTTPURLResponse(url: URL(string: "https://keeper.test/api/v1/auth/login")!, statusCode: 204, httpVersion: nil, headerFields: [
            "Set-Cookie": "cpa_usage_keeper_session=abc123; Path=/; HttpOnly; Secure; SameSite=Lax",
        ])!
        #expect(try api.decodeLogin(response: response) == "abc123")
    }

    @Test func wrongPasswordIsUnauthorized() {
        #expect(throws: HubError.unauthorized) { try api.decodeLogin(response: httpResponse(401)) }
    }

    @Test func eventsRequestAsksForOneCursorPageWithTheSession() throws {
        let request = api.eventsRequest(session: "abc123", start: "2026-09-01", end: "2026-11-29", cursor: "next")
        let url = try #require(request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        #expect(url.path == "/api/v1/usage/events")
        let query = Dictionary(uniqueKeysWithValues: (url.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query == ["range": "custom", "start": "2026-09-01", "end": "2026-11-29", "page_size": "100", "cursor_mode": "true", "cursor": "next"])
        #expect(request.value(forHTTPHeaderField: "Cookie") == "cpa_usage_keeper_session=abc123")
    }

    @Test func decodesEventsWithCacheTakenOutOfInput() throws {
        let page = try api.decodeEvents(fixture("keeper-events"), response: httpResponse(200))

        #expect(page.nextCursor == "older-page")
        #expect(page.events.count == 2)
        let first = page.events[0]
        #expect(first.id == "keeper:12")
        #expect(first.timestamp == date("2026-11-28T08:30:00.123456789Z"))
        #expect(first.account == AccountID(rawValue: "aaaa1111bbbb2222"))
        #expect(first.model == "claude-opus-5-5")
        #expect(first.tokens == TokenCounts(input: 100, output: 300, cacheRead: 1000, cacheWrite: 400))

        let failed = page.events[1]
        #expect(failed.account == nil)
        #expect(failed.tokens == TokenCounts())
        #expect(failed.provider == .codex)
    }

    @Test func lastPageHasNoCursor() throws {
        let json = #"{"events":[],"next_cursor":"ignored","has_more":false}"#
        #expect(try api.decodeEvents(Data(json.utf8), response: httpResponse(200)).nextCursor == nil)
    }
}
