import Foundation
import Testing
@testable import HubbarCore

struct ConfigTests {
    func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "hubbar-tests-\(UUID().uuidString)")
            .appending(path: "hubbar.json")
    }

    @Test func missingFileIsAnEmptyConfig() throws {
        let store = ConfigStore(file: tempFile())
        #expect(try store.load() == Config())
    }

    @Test func savedConfigLoadsBack() throws {
        let store = ConfigStore(file: tempFile())
        let config = Config(sources: [.cliProxy(url: URL(string: "https://hub.test")!)])
        try store.save(config)
        #expect(try store.load() == config)
    }

    private func written(_ json: String) throws -> URL {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: file)
        return file
    }

    private func files(beside file: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).sorted()
    }

    @Test func readsHandWrittenFiles() throws {
        let file = try written(#"{ "sources": [{ "id": "hub", "kind": "cliProxy", "options": { "url": "https://hub.test" } }] }"#)
        #expect(try ConfigStore(file: file).load().sources.first?.url == URL(string: "https://hub.test"))
    }

    @Test func anOldHubBecomesASourceUnlessOneTookItOver() throws {
        let old = #""hub": {"url": "https://hub.test"}, "usageKeeper": {"url": "https://keeper.test"}"#
        let hub = SourceConfig.cliProxy(id: "hub", url: URL(string: "https://hub.test")!, usageKeeperURL: URL(string: "https://keeper.test")!)
        #expect(try ConfigStore(file: written("{\(old)}")).load() == Config(sources: [hub]))

        let withMachine = try ConfigStore(file: written(#"{\#(old), "sources": [{"id": "m", "kind": "machine"}]}"#)).load()
        #expect(withMachine.sources == [hub, SourceConfig(id: "m", kind: .machine)])

        let taken = try ConfigStore(file: written(#"{\#(old), "sources": [{"id": "hub", "kind": "cliProxy", "options": {"url": "https://new.test"}}]}"#)).load()
        #expect(taken.sources == [.cliProxy(id: "hub", url: URL(string: "https://new.test")!)])
    }

    @Test func anOldFileIsKeptBesideTheFirstWrite() throws {
        let old = #"{"hub": {"url": "https://hub.test"}}"#
        let file = try written(old)
        let store = ConfigStore(file: file)
        try store.save(store.load())
        try store.save(store.load())
        #expect(try files(beside: file) == ["hubbar.json", "hubbar.json.old"])
        #expect(try String(contentsOf: file.appendingPathExtension("old"), encoding: .utf8) == old)

        // The same old file put back is not kept twice; another one is, and the first copy stays.
        try Data(old.utf8).write(to: file)
        try store.save(store.load())
        #expect(try files(beside: file).count == 2)
        try Data(#"{"pools": []}"#.utf8).write(to: file)
        try store.save(store.load())
        #expect(try files(beside: file) == ["hubbar.json", "hubbar.json.old", "hubbar.json.old-2"])
        #expect(try String(contentsOf: file.appendingPathExtension("old"), encoding: .utf8) == old)
    }

    @Test func anOldFileThatCannotBeKeptIsNotWrittenOver() throws {
        let file = try written(#"{"pools": []}"#)
        let folder = file.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        #expect(throws: (any Error).self) { try ConfigStore(file: file).save(Config()) }
        #expect(try String(contentsOf: file, encoding: .utf8) == #"{"pools": []}"#)
    }

    @Test func aLinkedFileStaysLinked() throws {
        let real = try written(#"{"pools": []}"#)
        let link = tempFile()
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try ConfigStore(file: link).save(Config(poolOrder: ["a"]))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
        #expect(try ConfigStore(file: real).load().poolOrder == ["a"])
        #expect(try files(beside: link) == ["hubbar.json", "hubbar.json.old"])
    }

    @Test func brokenFileIsReportedWithItsPath() throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: file)
        #expect {
            try ConfigStore(file: file).load()
        } throws: { error in
            guard case let ConfigError.unreadable(path, _) = error else { return false }
            return path == file.path
        }
    }

    @Test func defaultLocationIsInDotConfig() {
        let home = URL(filePath: "/Users/someone")
        #expect(ConfigStore.defaultFile(home: home).path == "/Users/someone/.config/hubbar/hubbar.json")
    }
}
