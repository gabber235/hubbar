import AppKit
import Foundation
@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI
import SwiftUI
import Testing

/// A source that can't be read is told on its card, in the live bar, and by the editor's test.
@MainActor
struct StudioProblemsTests {
    func troubled() -> MenuContent {
        var content = Sample.small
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

    @Test func aSourceThatCantBeReadSaysSoOnItsCardInTheLiveBarAndInItsEditor() async throws {
        let content = troubled()
        let layout = content.layout
        let actions = StudioActions(testSource: { _, _ in SourceCheck(ok: true, words: "Connected.") })
        for (selection, words) in [(nil, []), (StudioSelection.source("mac-studio"), ["Test connection", "offline"]), (.source("hub"), ["Test connection"])] {
            try await draw(
                InfiniteCanvasStudio(layout: .constant(layout), content: content.with(layout), actions: actions, selection: selection),
                1100, 760, says: ["Can't read Mac Studio", "Numbers from 12 min ago"] + words
            )
        }
        for check in [SourceCheck(ok: true, words: "Connected. 3 accounts."), SourceCheck(ok: false, words: "Nothing answers at build.")] {
            try await draw(SourceCheckLabel(check: check), 300, 40, says: [check.words])
        }
    }
}
