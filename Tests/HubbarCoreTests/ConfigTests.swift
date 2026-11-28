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
        let config = Config(hub: .init(url: URL(string: "https://hub.test")!))
        try store.save(config)
        #expect(try store.load() == config)
    }

    @Test func readsHandWrittenFiles() throws {
        let file = tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{ "hub": { "url": "https://hub.test" } }"#.utf8).write(to: file)
        #expect(try ConfigStore(file: file).load().hub?.url == URL(string: "https://hub.test"))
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
