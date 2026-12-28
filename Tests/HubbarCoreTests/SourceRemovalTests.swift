import Foundation
@testable import HubbarCore
import Testing

extension Result where Failure == HubbarEngine.Refusal {
    var problem: String? { if case let .failure(refusal) = self { refusal.message } else { nil } }
}

/// Removing sources and undoing it. A key can't be typed again from memory, so whatever fails, it is
/// either still in the Keychain or in the hands of whoever can undo.
@MainActor
struct SourceRemovalTests {
    private nonisolated static let keys = ["source:hub:management-key": "key", "source:hub:usage-keeper-password": "pw", "source:a:token": "t"]
    private let hub = SourceConfig.cliProxy(url: URL(string: "http://hub.test")!)
    private let machine = SourceConfig.machine("a", host: "a.test")

    private func rig() throws -> EngineRig {
        let rig = try EngineRig(Config(sources: [hub, machine]), secrets: Self.keys)
        rig.engine.start()
        return rig
    }

    private func expectUnchanged(_ rig: EngineRig, sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(rig.secrets.all == Self.keys, sourceLocation: sourceLocation)
        #expect(try rig.saved().sources == [hub, machine], sourceLocation: sourceLocation)
        #expect(rig.engine.config.sources == [hub, machine], sourceLocation: sourceLocation)
    }

    @Test func aRemovedSourceComesBackWithItsSecrets() async throws {
        let rig = try rig()
        for host in ["a.test"] { rig.web.answer(host, json: EngineRig.machineJSON("a")) }
        let removed = try rig.engine.replaceSources([hub]).get()
        #expect(rig.secrets.all["source:a:token"] == nil)
        let gone = try rig.engine.replaceSources([hub, machine], restoring: removed).get()
        try expectUnchanged(rig)
        #expect(gone.bySource.isEmpty)
        try await rig.until("it is read again") { rig.engine.readings.machines.map(\.id) == ["a"] }
        #expect(rig.web.requests("a.test").last?.value(forHTTPHeaderField: "Authorization") == "Bearer t")
    }

    /// The first hub's keys may still be where hubbar's first version kept them.
    @Test func keysInTheirOldPlaceComeBackToo() throws {
        let rig = try EngineRig(Config(sources: [hub]), secrets: ["management-key": "key"])
        let removed = try rig.engine.replaceSources([]).get()
        #expect(rig.secrets.all.isEmpty)
        _ = try rig.engine.replaceSources([hub], restoring: removed).get()
        #expect(rig.secrets.all == ["source:hub:management-key": "key"])
    }

    /// A Keychain that can't be read gives nothing to undo with, so nothing is removed.
    @Test func aKeychainThatCannotBeReadStopsTheRemovalUntilItCan() throws {
        let rig = try rig()
        rig.secrets.trouble.withLock { $0 = .refusesReads }
        #expect(rig.engine.replaceSources([]).problem?.hasPrefix("Could not save the sources: ") == true)
        rig.secrets.trouble.withLock { $0 = nil }
        try expectUnchanged(rig)

        let removed = try rig.engine.replaceSources([]).get()
        #expect(rig.secrets.all.isEmpty)
        _ = try rig.engine.replaceSources([hub, machine], restoring: removed).get()
        try expectUnchanged(rig)
    }

    /// The first keys are gone already when a later one can't be deleted.
    @Test(arguments: keys.keys.sorted()) func aKeyThatCannotBeDeletedPutsTheRestBack(_ stuck: String) throws {
        let rig = try rig()
        rig.secrets.trouble.withLock { $0 = .refusesDelete(stuck) }
        #expect(rig.engine.replaceSources([]).problem != nil)
        try expectUnchanged(rig)
        rig.secrets.trouble.withLock { $0 = nil }
        _ = try rig.engine.replaceSources([]).get()
        #expect(rig.secrets.all.isEmpty)
    }

    /// When even putting back fails, it names whose key to paste again.
    @Test func aKeyThatIsLostIsSaid() throws {
        let rig = try rig()
        rig.secrets.trouble.withLock { $0 = .breaksAtDelete("source:hub:usage-keeper-password") }
        let problem = try #require(rig.engine.replaceSources([machine]).problem)
        #expect(problem.contains("The key of \(hub.displayName) could not be put back"), "\(problem)")
        #expect(try rig.saved().sources == [hub, machine])
    }

    @Test func aFileThatCannotBeSavedKeepsTheKeys() throws {
        let rig = try rig(), folder = rig.file.deletingLastPathComponent().path
        func lock(_ locked: Bool) throws { try FileManager.default.setAttributes([.posixPermissions: locked ? 0o500 : 0o700], ofItemAtPath: folder) }
        defer { try? lock(false) }
        try lock(true)
        #expect(rig.engine.replaceSources([]).problem != nil)
        try expectUnchanged(rig)
        #expect(rig.engine.upsertSource(machine, secrets: ["token": "new"]) != nil)
        try expectUnchanged(rig)

        try lock(false)
        let removed = try rig.engine.replaceSources([hub]).get()
        try lock(true)
        #expect(rig.engine.replaceSources([hub, machine], restoring: removed).problem != nil)
        #expect(rig.secrets.all["source:a:token"] == nil)
        try lock(false)
        _ = try rig.engine.replaceSources([hub, machine], restoring: removed).get()
        try expectUnchanged(rig)
    }

    @Test(arguments: [MemorySecrets.Trouble.refusesWrites, .garblesWrites]) func anUndoTheKeychainRefusesCanBeTriedAgain(_ trouble: MemorySecrets.Trouble) throws {
        let rig = try rig()
        let removed = try rig.engine.replaceSources([hub]).get()
        rig.secrets.trouble.withLock { $0 = trouble }
        #expect(rig.engine.replaceSources([hub, machine], restoring: removed).problem != nil)
        #expect(rig.secrets.all["source:a:token"] == nil)
        #expect(try rig.saved().sources == [hub])
        rig.secrets.trouble.withLock { $0 = nil }
        _ = try rig.engine.replaceSources([hub, machine], restoring: removed).get()
        try expectUnchanged(rig)
    }

    /// The ready made starts always use the same ids. What they make has no key, and stays so
    /// through every undo and redo, while the old source gets its own back.
    @Test func aNewSourceWithAnOldIDNeverGetsItsKey() throws {
        let rig = try rig()
        let ofOld = try rig.engine.replaceSources([hub]).get()
        #expect(rig.engine.upsertSource(machine, secrets: [:]) == nil)
        #expect(rig.secrets.all["source:a:token"] == nil)
        let ofNew = try rig.engine.replaceSources([hub]).get()
        _ = try rig.engine.replaceSources([hub, machine], restoring: ofNew).get()
        #expect(rig.secrets.all["source:a:token"] == nil)
        _ = try rig.engine.replaceSources([hub]).get()
        _ = try rig.engine.replaceSources([hub, machine], restoring: ofOld).get()
        try expectUnchanged(rig)
        // Without the step that removed it, a source comes back without its key.
        _ = try rig.engine.replaceSources([hub]).get()
        _ = try rig.engine.replaceSources([hub, machine]).get()
        #expect(rig.secrets.all["source:a:token"] == nil)
    }

    @Test func removedSecretsAreNeverPrinted() throws {
        let removed = try rig().engine.replaceSources([]).get()
        var dumped = ""
        dump(removed, to: &dumped)
        for text in ["\(removed)", String(reflecting: removed), dumped] { #expect(!text.contains("pw"), "\(text)") }
    }
}
