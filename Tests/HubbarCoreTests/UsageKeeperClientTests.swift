import Foundation
import Synchronization
import Testing
@testable import HubbarCore

/// Plays Usage Keeper: a login and pages of events, newest first, with every request recorded.
final class FakeKeeper: Sendable {
    let pages: [String?: (events: [(id: Int, iso: String)], next: String?)]
    let requests = Mutex<[URLRequest]>([])
    let expiredSessions = Mutex<Set<String>>([])
    let issued = Mutex(0)

    init(pages: [String?: (events: [(id: Int, iso: String)], next: String?)]) {
        self.pages = pages
    }

    var transport: UsageKeeperClient.Transport {
        { request in try self.answer(request) }
    }

    var paths: [String] { requests.withLock { $0.compactMap { $0.url?.path } } }

    func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.withLock { $0.append(request) }
        let url = request.url!
        if url.path == "/api/v1/auth/login" {
            let session = issued.withLock { $0 += 1; return "s\($0)" }
            return (Data(), HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: ["Set-Cookie": "cpa_usage_keeper_session=\(session); Path=/"])!)
        }
        let cookie = request.value(forHTTPHeaderField: "Cookie") ?? ""
        if expiredSessions.withLock({ $0.contains(String(cookie.split(separator: "=").last ?? "")) }) {
            return (Data(), HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!)
        }
        let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "cursor" }?.value
        let page = pages[cursor]!
        let events = page.events.map { #"{"id":"\#($0.id)","timestamp":"\#($0.iso)","model":"claude-opus-5-5","auth_index":"a","tokens":{"input_tokens":1,"output_tokens":1}}"# }
        let body = #"{"events":[\#(events.joined(separator: ","))],"next_cursor":"\#(page.next ?? "")","has_more":\#(page.next != nil)}"#
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

struct UsageKeeperClientTests {
    let store = try! HistoryStore(file: nil)
    let now = date("2026-11-28T12:00:00Z")

    func client(_ keeper: FakeKeeper) -> UsageKeeperClient {
        UsageKeeperClient(api: UsageKeeperAPI(baseURL: URL(string: "https://keeper.test")!), password: "pw", transport: keeper.transport)
    }

    @Test func firstSyncReadsEveryPage() async throws {
        let keeper = FakeKeeper(pages: [
            nil: ([(3, "2026-11-28T11:00:00Z"), (2, "2026-11-28T10:00:00Z")], "p2"),
            "p2": ([(1, "2026-11-27T09:00:00Z")], nil),
        ])
        #expect(try await client(keeper).sync(into: store, now: now) == 3)
        #expect(keeper.paths == ["/api/v1/auth/login", "/api/v1/usage/events", "/api/v1/usage/events"])
    }

    @Test func laterSyncStopsOnceItReachesWhatTheStoreHas() async throws {
        try store.insert([UsageEvent(id: "keeper:2", timestamp: date("2026-11-28T10:00:00Z"), account: nil, model: "m", tokens: TokenCounts())])
        let keeper = FakeKeeper(pages: [
            nil: ([(4, "2026-11-28T11:50:00Z"), (3, "2026-11-28T09:40:00Z")], "p2"),
            "p2": ([(1, "2026-11-27T09:00:00Z")], nil),
        ])
        #expect(try await client(keeper).sync(into: store, now: now) == 2)
        #expect(keeper.paths.filter { $0.hasSuffix("events") }.count == 1)
    }

    @Test func logsInAgainWhenTheSessionExpires() async throws {
        let keeper = FakeKeeper(pages: [nil: ([(1, "2026-11-28T11:00:00Z")], nil)])
        let client = client(keeper)
        try await client.sync(into: store, now: now)
        keeper.expiredSessions.withLock { _ = $0.insert("s1") }
        try await client.sync(into: store, now: now)
        #expect(keeper.paths.filter { $0.hasSuffix("login") }.count == 2)
    }

    @Test func asksForTheWidestDayRangeEndingTodayInTheLocalTimeZone() {
        let range = UsageKeeperClient.dayRange(endingAt: now, in: TimeZone(identifier: "Europe/Amsterdam")!)
        #expect(range == ("2026-08-31", "2026-11-28"))
        // Just after midnight in Amsterdam it is still the day before in UTC.
        let late = UsageKeeperClient.dayRange(endingAt: date("2026-11-28T23:30:00Z"), in: TimeZone(identifier: "Europe/Amsterdam")!)
        #expect(late.end == "2026-11-29")
    }
}
