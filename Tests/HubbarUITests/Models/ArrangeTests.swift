import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import Testing

@MainActor
struct ArrangeTests {
    let now = date("2026-12-06T00:30:00Z")

    @Test func autoArrangeCentersConnectedNodesInsteadOfTopAligning() {
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 1, recentRequests: [], sourceID: "hub")
        let b = Account(id: AccountID(rawValue: "b"), provider: .claude, label: "b@example.com", status: .active, requestsServed: 0, recentRequests: [], sourceID: "hub")
        let agy = Account(id: AccountID(rawValue: "antigravity:gemini"), provider: .antigravity, label: "Gemini", status: .active, requestsServed: 0, recentRequests: [], sourceID: "antigravity")
        let pools = Pool.resolve(budgets: [
            Config.Budget(id: "p1", name: "Primary", steps: [.accounts(["a"])]),
            Config.Budget(id: "p2", name: "Overflow", steps: [.accounts(["b"])]),
            Config.Budget(id: "p3", name: "Gemini", steps: [.accounts(["antigravity:gemini"])]),
        ], accounts: [a, b, agy])
        let sources: [SourceConfig] = [
            .cliProxy(id: "hub", url: URL(string: "https://hub.example.net")!),
            .antigravity(id: "antigravity"),
        ]
        var layout = Layout.standard
        _ = layout.addColumn(to: "main", title: "Second", width: 320)
        let content = MenuContent(
            connection: .live,
            accounts: [a, b, agy],
            busy: a.id,
            quotas: [:],
            now: now,
            pools: pools,
            layout: layout,
            sources: sources
        )
        let wires = StudioLinks.links(in: StudioDocument(budgets: [], layout: layout), world: StudioWorld(sources: sources, accounts: content.accounts))
        let nodeSizes: [StudioNode: CGSize] = [
            .source("hub"): CGSize(width: 244, height: 100),
            .source("antigravity"): CGSize(width: 244, height: 100),
            .pool("p1"): CGSize(width: 244, height: 96),
            .pool("p2"): CGSize(width: 244, height: 96),
            .pool("p3"): CGSize(width: 244, height: 96),
            .item("main"): CGSize(width: 680, height: 700),
            .hover("pool-default"): CGSize(width: 328, height: 340),
        ]

        let arranged = StudioGraph.arrangedPositions(
            sources: sources,
            pools: pools,
            items: layout.items,
            hoverPanels: layout.hoverPanels,
            links: wires,
            nodeSizes: nodeSizes
        )

        let itemPos = arranged.positions[.item("main")]!
        let hoverPos = arranged.positions[.hover("pool-default")]!
        let hubPos = arranged.positions[.source("hub")]!
        let agyPos = arranged.positions[.source("antigravity")]!

        // Hover panel sits right of the wide 2-column Menu Bar Item without overlapping, and vertically centered against it.
        #expect(hoverPos.x > itemPos.x + 680)
        let itemMidY = itemPos.y + 350
        let hoverMidY = hoverPos.y + 170
        #expect(abs(hoverMidY - itemMidY) < 40)

        // Sources are centered near the pools they feed instead of pinned to y=60.
        #expect(hubPos.y > 100)
        #expect(agyPos.y > hubPos.y)
    }

    /// Before the studio has measured a menu card, the hover panel still leaves room for the menu's
    /// ghost column.
    @Test func arrangingLeavesRoomForTheGhostColumn() throws {
        let content = Sample.small
        let arranged = StudioGraph.arrangedPositions(
            sources: content.sources,
            pools: content.pools,
            items: content.layout.items,
            hoverPanels: content.layout.hoverPanels,
            links: []
        )
        let item = content.layout.items[0]
        let columns = item.columns.reduce(0.0) { $0 + max(240, $1.width) } + Double(max(0, item.columns.count - 1)) * 12
        let panel = try #require(content.layout.hoverPanels.first)
        let menu = try #require(arranged.positions[.item("main")])
        let hover = try #require(arranged.positions[.hover(panel.id)])
        // An editor opens between them, so it covers neither.
        #expect(hover.x >= menu.x + columns + Double(MenuItemCanvasCard.ghostSpace) + 28 + 340 + 2 * 18)
    }

    /// A budget with more steps has a taller card, and the one under it moves down for it.
    @Test func aLongBudgetPushesTheNextOneDown() throws {
        let budgets = [
            Config.Budget(id: "long", name: "Long", steps: [.accounts(["a"]), .accounts(["b"]), .accounts(["c"]), .credits("openrouter")]),
            Config.Budget(id: "next", name: "Next", steps: [.accounts(["d"])]),
        ]
        let content = Sample.live
        let scene = StudioScene(layout: .standard, content: MenuContent(connection: .live, accounts: content.accounts, busy: nil, quotas: [:], now: now, pools: Pool.resolve(budgets: budgets, accounts: content.accounts), layout: .standard, sources: content.sources), budgets: budgets)
        let card = BudgetCanvasCard(budget: budgets[0], budgets: budgets, content: scene.content, open: false, portY: 30, onSelect: {}, edit: { _ in }, wire: WirePort(drag: CanvasDragHandler(changed: { _, _ in }, ended: {})))
        let height = size(of: card, offered: CGSize(width: 400, height: 600)).height
        #expect(scene.origin(.pool("next")).y >= scene.origin(.pool("long")).y + height)
    }

    /// An account a removed budget lets go has no spot yet, and must not land on a card that has.
    @Test func aBoxWithoutASpotCoversNoOther() {
        let content = Sample.live
        let budgets = [Config.Budget(id: "claude-spare", name: "Claude spare", steps: [.accounts(["a"])])]
        let freed = MenuContent(connection: .live, accounts: content.accounts, busy: nil, quotas: [:], now: now, pools: Pool.resolve(budgets: budgets, accounts: content.accounts), layout: Sample.studioLayout, sources: content.sources)
        let scene = StudioScene(layout: Sample.studioLayout, content: freed, budgets: budgets)
        #expect(scene.pools.contains { $0.id == "b" })
        let boxes = scene.nodes.map { CGRect(origin: scene.origin($0), size: CGSize(width: 200, height: 90)) }
        for (index, box) in boxes.enumerated() {
            #expect(!boxes.dropFirst(index + 1).contains { $0.intersects(box) })
        }
    }
}
