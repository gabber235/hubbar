import AppKit
@testable import HubbarCore
import HubbarSample
@testable import HubbarUI
import SwiftUI
import Testing

@MainActor
struct MenuHeightTests {
    let now = date("2026-12-06T00:30:00Z")

    @Test func menuViewCapsHeightWhenTallAndStaysNaturalWhenShort() {
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 10, recentRequests: [], sourceID: "hub")
        let pools = (1 ... 12).map { i in Pool(id: "p\(i)", name: "Pool \(i)", accounts: [a.id]) }
        let tallLayout = Layout(
            menuBar: [Block(.name)],
            menu: [
                Block(.outlook, width: .wide),
                Block(.used, width: .wide),
                Block(each: .budget),
                Block(each: .account),
            ],
            hover: []
        )
        let content = MenuContent(
            connection: .live,
            accounts: [a],
            busy: a.id,
            quotas: [a.id: [QuotaWindow(length: .weekly, usedPercent: 40, resetsAt: now.addingTimeInterval(3 * 86_400))]],
            now: now,
            pools: pools,
            layout: tallLayout
        )

        let uncapped = size(of: MenuView(content: content), offered: CGSize(width: 340, height: 1400))
        let capped = size(of: MenuView(content: content, maxHeight: 360), offered: CGSize(width: 340, height: 1400))
        #expect(uncapped.height > 420)
        #expect(capped.height <= 365)

        let shortLayout = Layout(menuBar: [], menu: [Block(.name, width: .wide)], hover: [])
        let shortContent = content.with(shortLayout)
        let shortCapped = size(of: MenuView(content: shortContent, maxHeight: 600), offered: CGSize(width: 340, height: 800))
        #expect(shortCapped.height < 260)
    }

    /// The live popover offers the menu more height than it needs. A menu with columns must still
    /// keep its own height, or the popover shows the middle of a taller layout, cut off at the top.
    @Test func menuWithColumnsKeepsItsOwnHeightWhenOfferedMore() {
        let a = Account(id: AccountID(rawValue: "a"), provider: .claude, label: "a@example.com", status: .active, requestsServed: 10, recentRequests: [], sourceID: "hub")
        let entry = MenuBarEntry(
            id: "main",
            name: "Main",
            columns: [
                MenuColumn(id: "c1", width: 320, blocks: [Block(.outlook, width: .wide), Block(.used, width: .wide)]),
                MenuColumn(id: "c2", width: 320, blocks: [Block(each: .account)]),
            ],
            presentation: .columns
        )
        let content = MenuContent(
            connection: .live,
            accounts: [a],
            busy: a.id,
            quotas: [a.id: [QuotaWindow(length: .weekly, usedPercent: 40, resetsAt: now.addingTimeInterval(3 * 86_400))]],
            now: now,
            pools: [Pool(id: "p", name: "Pool", accounts: [a.id])],
            layout: Layout(menuBar: [], menu: [], hover: [])
        )

        let menu = NSHostingController(rootView: MenuView(content: content, entry: entry, maxHeight: 1000) {})
        let natural = menu.view.fittingSize
        let offered = menu.sizeThatFits(in: CGSize(width: natural.width, height: 2000))
        #expect(natural.height < 600)
        #expect(offered.height == natural.height, "natural \(natural) offered \(offered)")
    }
}

@MainActor
struct MenuWidthTests {
    /// Both edges of a menu with columns keep the same air: its width is the columns' content, the
    /// gaps between them, and one edge on each side.
    @Test(arguments: [[320.0, 320], [200, 400, 280]]) func columnsLeaveTheSameAirOnBothSides(widths: [Double]) {
        let entry = MenuBarEntry(name: "Main", columns: widths.map { MenuColumn(width: $0, blocks: [Block(.outlook, width: .wide)]) }, presentation: .columns)
        let content = widths.map { max(240, $0) - 36 }.reduce(0, +)
        let width = size(of: MenuView(content: Sample.live, entry: entry), offered: CGSize(width: 1400, height: 600)).width
        #expect(Double(width) == content + 33 * Double(widths.count - 1) + 36)
    }
}
