import AppKit
import Foundation
@testable import HubbarCore
@testable import HubbarUI
import SwiftUI
import Testing

/// A source that can't be read is told on its card, in the live bar, and by the editor's test.
@MainActor
struct StudioProblemsTests {
    let studio = StudioAndBlocksViewTests()

    func troubled() -> MenuContent {
        var content = studio.richContent()
        content.lastSeen = ["mac-studio": content.now.addingTimeInterval(-12 * 60)]
        content.sources.append(SourceConfig(id: "paused", kind: .machine, name: "Paused box", enabled: false))
        content.sourceHealth["paused"] = .failed("down")
        return content
    }

    @Test func troublesAreTheTurnedOnSourcesThatFailed() {
        let content = troubled()
        #expect(content.troubles == [SourceTrouble(id: "mac-studio", name: "Mac Studio", message: "offline")])
        #expect(content.staleWords(for: "mac-studio") == "Numbers from 12 min ago")
        #expect(content.staleWords(for: "hub") == nil)

        let other = SourceTrouble(id: "hub", name: "CLIProxy Hub", message: "x")
        #expect(StudioProblemLine.words([]) == "")
        #expect(StudioProblemLine.words(content.troubles) == "Can't read Mac Studio")
        #expect(StudioProblemLine.words(content.troubles + [other]) == "Can't read Mac Studio, and 1 more")
    }

    @Test func troublesAreDrawn() {
        let content = troubled()
        let layout = content.layout
        let actions = StudioActions(testSource: { _, _ in SourceCheck(ok: true, words: "Connected.") })
        for selection in [nil, StudioSelection.source("mac-studio"), .source("hub")] {
            let drawn = render(
                InfiniteCanvasStudio(layout: .constant(layout), content: content.with(layout), actions: actions, selection: selection),
                size: CGSize(width: 1100, height: 760)
            )
            #expect(drawn.width > 0)
        }
        let bar = render(StudioLiveMenuBar(items: layout.items, content: content, selectedItemID: nil, troubles: content.troubles, open: { _ in }), size: CGSize(width: 1100, height: 48))
        #expect(bar.width > 0)
        for check in [SourceCheck(ok: true, words: "Connected. 3 accounts."), SourceCheck(ok: false, words: "Nothing answers at build.")] {
            #expect(render(SourceCheckLabel(check: check), size: CGSize(width: 300, height: 40)).width > 0)
        }
    }
}
