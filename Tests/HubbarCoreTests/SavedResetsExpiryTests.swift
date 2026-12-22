import Foundation
@testable import HubbarCore
import Testing

/// Saved resets from the hub to what the app shows. When they expire is a question of its own;
/// refusing it must not cost the limits or the count.
@MainActor
struct SavedResetsExpiryTests {
    enum Expiry { case granted, refused, unanswered }

    @Test(arguments: [(Expiry.granted, date("2026-12-09T00:00:00Z")), (.refused, nil), (.unanswered, nil)] as [(Expiry, Date?)])
    func aRefusedExpiryCostsOnlyTheDate(expiry: Expiry, soonest: Date?) async throws {
        let hub = SourceConfig.cliProxy(url: URL(string: "http://hub.test")!)
        let rig = try EngineRig(Config(sources: [hub]), secrets: ["source:hub:management-key": "key"])
        let accounts = try fixture("auth-files")
        rig.web.answer("hub.test") { request in
            if request.url!.path.hasSuffix("auth-files") { return (200, accounts) }
            let asked = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            func provider(_ status: Int, _ body: String) throws -> (Int, Data) {
                (200, try JSONSerialization.data(withJSONObject: ["status_code": status, "body": body]))
            }
            guard asked.contains("wham") else { return try provider(404, "") }
            guard asked.contains("rate-limit-reset-credits") else {
                return try provider(200, #"{"rate_limit":{"primary_window":{"used_percent":22,"limit_window_seconds":604800}},"rate_limit_reset_credits":{"available_count":2}}"#)
            }
            switch expiry {
            case .granted: return try provider(200, #"{"credits":[{"status":"available","expires_at":"2026-12-09T00:00:00Z"}]}"#)
            case .refused: return try provider(403, "refused")
            case .unanswered: throw URLError(.timedOut)
            }
        }
        rig.engine.start()
        try await rig.until("the hub answers") { rig.engine.readings.lastSeen.count == 1 }

        let readings = rig.engine.readings
        let codex = try #require(readings.accounts.first { $0.provider == .codex })
        #expect(readings.quotas[codex.id]?.map(\.usedPercent) == [22])
        #expect(readings.savedResets == [codex.id: SavedResets(count: 2, soonestExpiry: soonest)])
    }
}
