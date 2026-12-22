import Foundation
@testable import HubbarCore
import Testing

/// The first hub's secrets move to its own items, and whatever goes wrong, none is ever lost.
struct SourceSecretsTests {
    let old = ["management-key": "key"]
    let new = ["source:hub:management-key": "key"]

    private func move(_ items: [String: String], _ trouble: MemorySecrets.Trouble? = nil) throws -> (left: [String: String], read: String?) {
        let store = MemorySecrets(items)
        store.trouble.withLock { $0 = trouble }
        SourceSecrets(store: store).moveOld("management-key", of: "hub")
        store.trouble.withLock { $0 = nil }
        return (store.all, try SourceSecrets(store: store).read("management-key", of: "hub"))
    }

    @Test func anOldSecretMovesOnceItReadsBack() throws {
        #expect(try move(old) == (new, "key"))
        #expect(try move(new) == (new, "key"))
        // Moved before, but the old one stayed.
        #expect(try move(old.merging(new) { $1 }) == (new, "key"))
        #expect(try move([:]) == ([:], nil))
    }

    @Test func aMoveThatFailsLeavesTheOldSecretInUse() throws {
        #expect(try move(old, .refusesWrites) == (old, "key"))
        #expect(try move(old, .garblesWrites) == (old, "key"))
        #expect(try move(old, .refusesReads) == (old, "key"))
    }

    @Test func aDifferentOldSecretIsNotDropped() throws {
        let both = ["management-key": "older", "source:hub:management-key": "key"]
        #expect(try move(both) == (both, "key"))
    }

    @Test func onlyTheFirstHubHasOldSecrets() throws {
        let store = MemorySecrets(old)
        let secrets = SourceSecrets(store: store)
        secrets.moveOld("management-key", of: "hub-2")
        #expect(try secrets.read("management-key", of: "hub-2") == nil)
        #expect(try secrets.read("token", of: "hub") == nil)
        #expect(store.all == old)
    }

    @Test func writingReplacesAndDeletingRemovesBoth() throws {
        let store = MemorySecrets(old)
        let secrets = SourceSecrets(store: store)
        store.trouble.withLock { $0 = .garblesWrites }
        #expect(throws: SecretError.self) { try secrets.write("fresh", "management-key", of: "hub") }
        #expect(store.all["management-key"] == "key")
        store.trouble.withLock { $0 = nil }
        try secrets.write("fresh", "management-key", of: "hub")
        #expect(store.all == ["source:hub:management-key": "fresh"])

        let both = MemorySecrets(old.merging(new) { $1 })
        try SourceSecrets(store: both).delete("management-key", of: "hub")
        #expect(both.all.isEmpty)
    }
}
