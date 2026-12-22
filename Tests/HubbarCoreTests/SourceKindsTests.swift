import Foundation
@testable import HubbarCore
import Testing

/// What each kind of source declares, which the editor, the Keychain and polling go by.
struct SourceKindsTests {
    /// Saved files and Keychain items use these keys, so they can never change.
    @Test func savedKeysStayAsTheyAre() {
        let keys = Dictionary(uniqueKeysWithValues: SourceKinds.all.map { kind in
            (kind.declaration.kind.rawValue, [kind.declaration.settings.map(\.key), kind.declaration.secrets.map(\.key)])
        })
        #expect(keys == [
            "cliProxy": [["url", "usageKeeperURL"], ["management-key", "usage-keeper-password"]],
            "antigravity": [["cliPath", "pollSeconds"], []],
            "machine": [["url", "pollSeconds", "alertCPU", "alertMemory", "alertDisk"], ["token"]],
            "cloudCredits": [["provider", "url"], ["token"]],
        ])
        #expect(SourceSecrets.item("token", of: "openrouter").account == "source:openrouter:token")
    }

    @Test func theFirstHubKeepsPlainAccountIDs() {
        let raw = AccountID(rawValue: "b")
        #expect(SourceConfig(id: "hub", kind: .cliProxy).accountID(raw).rawValue == "b")
        #expect(SourceConfig(id: "hub-2", kind: .cliProxy).accountID(raw).rawValue == "hub-2:b")
    }

    @Test(arguments: [
        (SourceConfig.Kind.cliProxy, nil, 15.0), (.cliProxy, "5", 15), (.antigravity, nil, 120), (.antigravity, "5", 30),
        (.machine, nil, 10), (.machine, "1", 3), (.machine, "45", 45), (.machine, "inf", 10), (.machine, "soon", 10),
        (.cloudCredits, nil, 300), (.cloudCredits, "1", 60), (.cloudCredits, "1e12", 86_400),
    ])
    func paceFollowsTheSettingWithinReason(kind: SourceConfig.Kind, setting: String?, seconds: TimeInterval) throws {
        let source = SourceConfig(id: "x", kind: kind, options: setting.map { ["pollSeconds": $0] } ?? [:])
        #expect(try #require(SourceKinds.adapter(for: kind)).declaration.interval(for: source) == seconds)
    }
}
