import Foundation
import Testing
@testable import HubbarCore

struct KeychainTests {
    @Test func storesReplacesAndDeletesASecret() throws {
        let item = KeychainItem(service: "net.seamlezz.hubbar.tests.\(UUID().uuidString)", account: "management-key")
        defer { try? item.delete() }

        #expect(try item.read() == nil)
        try item.write("first")
        #expect(try item.read() == "first")
        try item.write("second")
        #expect(try item.read() == "second")
        try item.delete()
        #expect(try item.read() == nil)
    }
}
