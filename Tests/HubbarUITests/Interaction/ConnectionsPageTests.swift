import Foundation
import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import Testing

/// The Connections page as someone uses it, over made up services.
@MainActor
struct ConnectionsPageTests {
    private func page(waits: Bool = false) throws -> (screen: Screen, model: ProgramsModel, connections: ConnectionsModel) {
        let connections = Sample.connectionsModel(waits: waits), model = try Sample.programsModel(connections: connections)
        return (Screen(ProgramsView(model), size: CGSize(width: 1320, height: 800)), model, connections)
    }

    @Test func `a tile opens its fields, and says who uses it`() async throws {
        let (screen, model, _) = try page()
        try await screen.press(.words("Connections"))
        #expect(model.isConnecting)
        try await screen.press(.words("Machine agents, Atlas, Forge"))
        #expect(screen.shows(.words("Add a machine")))
        #expect(screen.shows(.words("Replace Token")))
        #expect(screen.shows(.words("In a program: source(\"machines\")")))
        try await screen.press(.words("Close"))
        #expect(!screen.shows(.words("Add a machine")))
    }

    @Test func `what waits for the person stands on top until it is allowed`() async throws {
        let (screen, _, connections) = try page(waits: true)
        #expect(connections.waiting.map(\.title) == ["Weather", "Forge"])
        try await screen.press(.words("Connections, 2 waiting for you"))
        #expect(screen.shows(.words("Weather needs an API key")))
        #expect(screen.shows(.words("https://forge.example.net")))
        try await screen.press(.words("Send the key there"))
        try await eventually("Forge no longer waits") { connections.waiting.map(\.title) == ["Weather"] }
    }

    @Test func `a word in the code leads to its connection`() throws {
        let (_, model, connections) = try page()
        model.chosen = "machines"
        let graph = try #require(model.shown?.graph)
        let mark = try #require(graph.code.first { graph.connection(of: $0) == "machines" })
        model.connect(mark)
        #expect(model.isConnecting)
        #expect(connections.isShowing("source:machines"))
        model.chosen = "usage"
        #expect(!model.isConnecting)
    }

    @Test func `the accounts that count together are changed on the tile they come from`() async throws {
        let (screen, model, connections) = try page()
        model.isConnecting = true
        try await screen.press(.words("CLI Proxy, 4 accounts"))
        #expect(screen.shows(.words("Budgets")))
        #expect(connections.budgets.alone.map(\.id) == ["c", "d"])
        try await screen.press(.words("Make a budget of codex-c@example.com"))
        #expect(connections.budgets.budgets.map(\.id) == ["claude", "claude-spare", "c"])
        try await screen.press(.words("Take out codex-c@example.com"))
        #expect(connections.budgets.budgets.map(\.id) == ["claude", "claude-spare"])
        try await screen.press(.words("Undo last"))
        #expect(connections.budgets.budgets.map(\.id) == ["claude", "claude-spare", "c"])
    }

    @Test func `a change made elsewhere since is not undone`() {
        let connections = Sample.connectionsModel()
        connections.changeBudgets { $0.renaming("claude", name: "Mine", short: nil) }
        #expect(connections.canUndoBudgets)
        connections.changeBudgets { $0.renaming("claude", name: "Ours", short: nil) }
        connections.undoBudgets()
        #expect(connections.budgets.budgets.first?.name == "Mine")
        connections.undoBudgets()
        #expect(connections.budgets.budgets.first?.name == "Claude")
        #expect(!connections.canUndoBudgets)
    }
}
