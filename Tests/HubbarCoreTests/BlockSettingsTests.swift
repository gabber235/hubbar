import Foundation
import SwiftUI
import Testing
@testable import HubbarCore
@testable import HubbarUI

/// What each metric offers on each surface, and what a block shows with nothing set.
@MainActor
struct BlockSettingsTests {
    @Test func widthsPickShapeNumberAndWordInTheMenuBar() {
        let compact = Block(.used, width: .compact).use(on: .menuBar)
        #expect(compact.look == .none && compact.isOn(.number) && !compact.isOn(.word))
        let wide = Block(.used, width: .wide).use(on: .menuBar)
        #expect(wide.look == .bar && wide.isOn(.word))
        #expect(Block(.name, width: .compact).use(on: .menuBar).choice(.name) == "short")
        // A machine's or credit account's number needs its symbol to say what it is.
        #expect(Block(.cpu, about: .follow(.machine), width: .compact).use(on: .menuBar).look == .icon)
    }

    @Test func aStoredChoiceWinsWhereItIsOffered() {
        #expect(Block(.used, options: ["look": "ring"]).use(on: .menuBar).look == .ring)
        #expect(Block(.used, options: ["count": "down"]).use(on: .menu).choice(.count) == "down")
        #expect(Block(.used, options: ["look": "columns"]).use(on: .menu).look == .bar)
        #expect(Block(.outlook, options: ["look": "forecast"]).use(on: .menu).look == .forecast)
        #expect(Block(.outlook, options: ["look": "forecast"]).use(on: .menuBar).look == .bar)
    }

    @Test func countingDownReadsWhatIsLeft() {
        let a = AccountID(rawValue: "a")
        let content = MenuContent(connection: .live, accounts: [], busy: nil, quotas: [a: [QuotaWindow(length: .weekly, usedPercent: 30, resetsAt: nil)]], now: .now, pools: [Pool(id: "p", name: "Pool", short: "P", accounts: [a])])
        #expect(Block(.used).reading(content)?.value == "30%")
        let left = Block(.used, about: .pool("p"), options: ["count": "down", "look": "battery"])
        #expect(left.reading(content)?.value == "70%")
        #expect(left.figure(content) == .battery(0.7))
    }

    @Test func aNumberStaysWhenThereIsNoGraph() {
        #expect(Block(.used, options: ["number": "off", "look": "none"]).use(on: .menuBar).isOn(.number))
        #expect(!Block(.used, options: ["number": "off", "look": "ring"]).use(on: .menuBar).isOn(.number))
    }

    /// Every metric is declared once per topic, starts with looks its own data shapes offer, and
    /// can be read and drawn on every surface about every kind of subject.
    @Test func everyMetricIsWhole() {
        let content = StudioAndBlocksViewTests().richContent()
        #expect(Set(MetricInfo.all.map { "\($0.topic) \($0.metric.rawValue)" }).count == MetricInfo.all.count)
        for info in MetricInfo.all {
            let looks = info.shapes.flatMap(\.looks) + [.none]
            #expect(looks.contains(info.look) && looks.contains(info.wideLook) && (looks + [.icon]).contains(info.barLook), "\(info.topic) \(info.title)")
            for subject in [Block.Subject.follow(info.topic), .each(info.topic), .all(info.topic)] {
                let block = Block(info.metric, about: subject, width: .wide)
                #expect((render(BlockStack(blocks: [block], content: content), size: CGSize(width: 320, height: 300)).width > 0) == BlockView.shows(block, content), "\(info.title) \(subject.text)")
                #expect(render(MenuBarStrip(blocks: [block], content: content), size: CGSize(width: 400, height: 24)).width > 0 || !BlockView.shows(block, content, on: .menuBar), "\(info.title) \(subject.text) bar")
            }
        }
        for topic in Block.Topic.allCases {
            #expect(topic.rowMetrics.allSatisfy { MetricInfo.of($0.metric, about: topic) != nil })
        }
    }

    /// A look the data cannot draw yet falls to the next one it can: a line of one sample is a bar.
    @Test func aLookWithoutItsDataFallsToTheNext() {
        var content = StudioAndBlocksViewTests().richContent()
        content.machines[0].history = []
        #expect(Block(.cpu, about: .follow(.machine)).figure(content) == .bar(content.machines[0].snapshot.cpuPercent / 100, color: Block(.cpu, about: .follow(.machine)).reading(content)!.tone.fill))
    }

    @Test func countdownsUseTheirTwoLargestUnits() {
        #expect(MetricInfo.countdown(4 * 86_400 + 3 * 3600 + 120) == "4d 3h")
        #expect(MetricInfo.countdown(3 * 3600 + 20 * 60) == "3h 20m")
        #expect(MetricInfo.countdown(20 * 60) == "20m")
    }
}
