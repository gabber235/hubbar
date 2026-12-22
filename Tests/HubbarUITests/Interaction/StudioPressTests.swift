import HubbarCore
import HubbarSample
import HubbarStage
import Testing

/// What pressing something in the studio does to what it edits. Nothing here is ever on screen.
/// Drags, keys, scrolls and right clicks need real events: those are plays (Sources/HubbarLook/Plays).
@MainActor
struct StudioPressTests {
    @Test func settingUpAStartingPointMakesItsSourceBudgetAndMenuBarItem() async throws {
        let stage = StudioStage(layout: .standard, budgets: [], sources: [])
        let screen = stage.screen()

        try await screen.press(.words("Set up"), inside: "start:aiSubscriptions")

        #expect(stage.sources?.map(\.id) == ["hub"])
        #expect(stage.budgets.map(\.id) == ["claude"])
        #expect(stage.layout.items.map(\.name) == ["Claude"])
        #expect(!screen.shows("start:aiSubscriptions"))
    }

    @Test func theLiveBarsAlertOpensItsBudgetWhereItCanBeTurnedOff() async throws {
        let stage = StudioStage()
        let screen = stage.screen()

        try await screen.press("live-alert")
        try await screen.press(.words("Alerts"), inside: "pool:claude-spare")
        try await screen.press("alert-switch")

        #expect(stage.budgets.first { $0.id == "claude-spare" }?.alert?.enabled == false)
        #expect(!screen.shows("live-alert"))
    }

    @Test func theLiveBarsProblemOpensItsSourceWhereItCanBeTested() async throws {
        let stage = StudioStage()
        stage.health = ["mac-studio": .failed("Nothing answers at mac-studio.local.")]
        stage.lastSeen = ["mac-studio": Sample.now.addingTimeInterval(-25 * 60)]
        stage.testAnswer = SourceCheck(ok: true, words: "Connected to mac-studio: 24 cores, 2 disks.")
        let screen = stage.screen()

        try await screen.press("live-problem")
        #expect(screen.texts.contains { $0.contains("Nothing answers at mac-studio.local.") })
        try await screen.press(.words("Test connection"), inside: "editor")

        #expect(stage.tests == 1)
        #expect(screen.shows(.words("Connected to mac-studio: 24 cores, 2 disks.")))
    }
}
