import Foundation
import Testing
@testable import HubbarCore

struct HubAPITests {
    let api = HubAPI(baseURL: URL(string: "https://hub.test")!, managementKey: "secret-key")

    @Test func accountsRequestTargetsAuthFilesWithBearerKey() {
        let request = api.accountsRequest()
        #expect(request.url?.absoluteString == "https://hub.test/v0/management/auth-files")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-key")
    }

    @Test func decodesEveryAccountWithItsActivity() throws {
        let snapshot = try api.decodeAccounts(fixture("auth-files"), response: httpResponse(200))

        #expect(snapshot.observedAt == date("2026-11-28T04:31:00Z"))
        #expect(snapshot.accounts.map(\.id.rawValue) == ["aaaa1111bbbb2222", "cccc3333dddd4444", "eeee5555ffff6666"])
        #expect(snapshot.accounts.map(\.provider) == [.claude, .claude, .codex])

        let one = snapshot.accounts[0]
        #expect(one.label == "one@example.com")
        #expect(one.status == .active)
        #expect(one.requestsServed == 142)
        #expect(one.recentRequests == [0, 79, 18])

        let two = snapshot.accounts[1]
        #expect(two.status == .unavailable(until: date("2026-11-28T09:00:00Z")))
        #expect(two.requestsServed == 60)

        #expect(snapshot.accounts[2].recentRequests == [])
    }

    @Test func rejectedKeyIsUnauthorized() {
        #expect(throws: HubError.unauthorized) {
            try api.decodeAccounts(Data("{}".utf8), response: httpResponse(401))
        }
    }

    @Test func otherHTTPFailuresKeepTheirStatus() {
        #expect(throws: HubError.http(status: 503)) {
            try api.decodeAccounts(Data(), response: httpResponse(503))
        }
    }

    @Test func unknownProviderIsKeptByName() throws {
        let json = #"{"files":[{"auth_index":"x","provider":"gemini","label":"g","status":"active","success":0,"failed":0}],"observed_at":"2026-11-28T04:31:00Z"}"#
        let snapshot = try api.decodeAccounts(Data(json.utf8), response: httpResponse(200))
        #expect(snapshot.accounts.first?.provider == .other("gemini"))
    }
}
