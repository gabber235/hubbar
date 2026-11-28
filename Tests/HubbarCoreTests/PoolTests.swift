import Foundation
import Testing
@testable import HubbarCore

struct PoolTests {
    func account(_ id: String) -> Account {
        Account(id: AccountID(rawValue: id), provider: .claude, label: "\(id)@example.com", status: .active, requestsServed: 0, recentRequests: [])
    }

    @Test func accountsInNoPoolGetOneOfTheirOwn() {
        let pools = Pool.resolve([Config.Pool(id: "main", name: "Main", accounts: ["a", "b"])], accounts: [account("a"), account("b"), account("c")])
        #expect(pools.map(\.id) == ["main", "c"])
        #expect(pools[0].accounts == [AccountID(rawValue: "a"), AccountID(rawValue: "b")])
        #expect(pools[1].name == "c")
    }

    @Test func membersTheHubNoLongerListsAreDroppedAndDuplicatesStayInTheFirstPool() {
        let pools = Pool.resolve([
            Config.Pool(id: "one", name: "One", accounts: ["a", "gone"]),
            Config.Pool(id: "two", name: "Two", accounts: ["a", "b"]),
        ], accounts: [account("a"), account("b")])
        #expect(pools.map(\.accounts) == [[AccountID(rawValue: "a")], [AccountID(rawValue: "b")]])
    }

    @Test func overflowToAnUnknownPoolOrItselfIsIgnored() {
        let pools = Pool.resolve([
            Config.Pool(id: "one", name: "One", accounts: ["a"], overflow: "nowhere"),
            Config.Pool(id: "two", name: "Two", accounts: ["b"], overflow: "two"),
        ], accounts: [account("a"), account("b")])
        #expect(pools.map(\.overflow) == [nil, nil])
    }

    @Test func chainFollowsOverflowAndStopsAtALoop() {
        let pools = Pool.resolve([
            Config.Pool(id: "one", name: "One", accounts: ["a"], overflow: "two"),
            Config.Pool(id: "two", name: "Two", accounts: ["b"], overflow: "one"),
        ], accounts: [account("a"), account("b")])
        #expect(Pool.chain(from: pools[0], in: pools).map(\.id) == ["one", "two"])
    }

    @Test func poolsAndAccountSettingsReadFromJSON() throws {
        let json = #"{"pools":[{"id":"main","name":"Main","accounts":["a"],"overflow":"spare","localLogs":true}],"accounts":{"b":{"usedOutsideHub":true}}}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        #expect(config.pools == [Config.Pool(id: "main", name: "Main", accounts: ["a"], overflow: "spare", localLogs: true)])
        #expect(config.accounts?["b"]?.usedOutsideHub == true)
    }

    @Test func shortNamesComeFromTheConfigOrTheInitials() {
        let pools = Pool.resolve([
            Config.Pool(id: "spare", name: "Claude spare", accounts: ["a"]),
            Config.Pool(id: "named", name: "Main", short: "Mainly", accounts: ["b"]),
        ], accounts: [account("a"), account("b")])
        #expect(pools.map(\.short) == ["CS", "Mai"])
        #expect(Pool.initials("codex-c") == "CC")
    }
}
