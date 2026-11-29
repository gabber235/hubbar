import Foundation
import Testing
@testable import HubbarCore
@testable import HubbarUI

/// What each block shows when set, and how layouts saved before settings existed keep their look.
@MainActor
struct BlockSettingsTests {
    @Test func oldMenuBarWidthsBecomeShapeNumberAndWord() {
        let compact = Block(kind: .used, width: .compact)
        #expect(compact.look(on: .menuBar) == .none)
        #expect(compact.isOn(.number, on: .menuBar))
        #expect(!compact.isOn(.word, on: .menuBar))

        let wide = Block(kind: .used, width: .wide)
        #expect(wide.look(on: .menuBar) == .bar)
        #expect(wide.isOn(.word, on: .menuBar))

        #expect(Block(kind: .name, width: .compact).choice(.name, on: .menuBar) == "short")
    }

    @Test func aStoredChoiceWinsWhenTheKindOffersIt() {
        var block = Block(kind: .used, options: ["look": "ring", "count": "down"])
        #expect(block.look(on: .menuBar) == .ring)
        #expect(block.countsDown(on: .menu))
        block.options["look"] = "columns"
        #expect(block.look(on: .menu) == .bar)
    }

    @Test func countingDownReadsWhatIsLeft() {
        let pool = Pool(id: "p", name: "Pool", short: "P", accounts: [AccountID(rawValue: "a")])
        let content = MenuContent(connection: .live, accounts: [], busy: nil, quotas: [AccountID(rawValue: "a"): [QuotaWindow(length: .weekly, usedPercent: 30, resetsAt: nil)]], now: .now, pools: [pool])
        #expect(UsedBlock.reading(pool, content)?.value == "30%")
        #expect(UsedBlock.reading(pool, content, down: true)?.value == "70%")
        let left = Block(kind: .used, subject: .pool("p"), options: ["count": "down", "look": "battery"])
        #expect(BlockView.figure(left, content) == .battery(0.7))
    }

    @Test func theMenuBarOffersOnlySmallLooks() {
        let looks = { (surface: Surface) in
            BlockSettings.of(.outlook, on: surface).first { $0.key == .look }?.choices.map(\.value) ?? []
        }
        #expect(looks(.menu).contains("forecast"))
        #expect(!looks(.menuBar).contains("forecast"))
        #expect(Block(kind: .outlook, options: ["look": "forecast"]).look(on: .menuBar) == .bar)
    }

    @Test func aLookTheKindNoLongerOffersFallsBack() {
        #expect(Block(kind: .used, options: ["look": "dial"]).look(on: .menu) == .bar)
    }

    @Test func countdownsUseTheirTwoLargestUnits() {
        #expect(ResetBlock.countdown(4 * 86_400 + 3 * 3600 + 120) == "4d 3h")
        #expect(ResetBlock.countdown(3 * 3600 + 20 * 60) == "3h 20m")
        #expect(ResetBlock.countdown(20 * 60) == "20m")
    }
}
