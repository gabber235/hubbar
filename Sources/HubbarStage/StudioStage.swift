import HubbarCore
import HubbarSample
import HubbarUI
import SwiftUI

/// The studio's editable state, as the app keeps it: what a test or a play changes through the
/// studio and then checks.
@MainActor @Observable
public final class StudioStage {
    public var layout: HubbarCore.Layout
    public var budgets: [Config.Budget]
    /// How many times the studio saved budgets, to tell one save from several.
    public private(set) var budgetSaves = 0
    /// Outlooks added to the sample's, for pools these budgets play out as.
    private let outlooks: [String: PoolOutlook]
    /// The sources, when they start from their own instead of the sample's; the studio adds to them.
    public var sources: [SourceConfig]?
    /// Source health and last good reads laid over the sample's.
    public var health: [String: SourceHealth] = [:]
    public var lastSeen: [String: Date] = [:]
    /// What the editor's Test connection answers, and how many times it was asked.
    public var testAnswer = SourceCheck(ok: true, words: "Connected.")
    public private(set) var tests = 0
    /// The box a menu asked the studio to go to. The studio takes it once it has gone there.
    public var goingTo: StudioSelection?
    /// How many times every source was read again.
    public fileprivate(set) var refreshes = 0

    /// By default the sample's own setup, with every box at a fixed spot.
    public init(
        layout: HubbarCore.Layout = Sample.studioLayout, budgets: [Config.Budget] = Sample.budgets,
        outlooks: [String: PoolOutlook] = [:], sources: [SourceConfig]? = nil
    ) {
        self.layout = layout
        self.budgets = budgets
        self.outlooks = outlooks
        self.sources = sources
    }

    public var content: MenuContent {
        var content = Sample.live
        if let sources { content.sources = sources }
        content.layout = layout
        content.pools = Pool.resolve(budgets: budgets, accounts: content.accounts)
        content.outlooks.merge(outlooks) { _, added in added }
        content.sourceHealth.merge(health) { _, added in added }
        content.lastSeen = lastSeen
        return content
    }

    /// The studio over this state, at the size tests, plays and stills of it use unless they say otherwise.
    public func screen(animated: Bool = false, size: CGSize = StudioStage.size, window: @MainActor (NSView) -> QuietWindow = QuietWindow.init(content:)) -> Screen {
        Screen(StudioStageView(stage: self), size: size, dark: true, animated: animated, window: window)
    }

    public static let size = CGSize(width: 1200, height: 800)

    fileprivate func save(_ budgets: [Config.Budget]) {
        self.budgets = budgets
        budgetSaves += 1
    }

    fileprivate func test() -> SourceCheck {
        tests += 1
        return testAnswer
    }
}

private struct StudioStageView: View {
    @Bindable var stage: StudioStage

    var body: some View {
        InfiniteCanvasStudio(
            layout: $stage.layout,
            content: stage.content,
            configuredBudgets: stage.budgets,
            actions: StudioActions(
                upsertSource: { source, _ in
                    if let index = stage.sources?.firstIndex(where: { $0.id == source.id }) {
                        stage.sources?[index] = source
                    } else {
                        stage.sources?.append(source)
                    }
                    return nil
                },
                replaceSources: { sources, _ in
                    stage.sources = sources
                    return .success(RemovedSecrets())
                },
                refresh: { stage.refreshes += 1 },
                replaceBudgets: { budgets in
                    stage.save(budgets)
                    return nil
                },
                testSource: { _, _ in stage.test() }
            ),
            goingTo: $stage.goingTo,
            thisMac: "Mac Studio"
        )
    }
}
