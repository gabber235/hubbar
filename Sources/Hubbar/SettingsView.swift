import HubbarCore
import HubbarUI
import SwiftUI

/// The unified hubbar Studio window: one infinite canvas where every Source, Pool, Menu Bar Item,
/// Multi-Column/Swipeable Menu, and Hover Panel sits together with live wires and inline settings.
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ForEach([model.layoutProblem, model.budgetProblem].compactMap(\.self), id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(8)
            }
            InfiniteCanvasStudio(
                layout: $model.layout,
                content: model.content,
                configuredBudgets: model.budgets,
                actions: model.actions,
                goingTo: $model.studioBox
            )
        }
        .environment(\.shortcutsFromAnywhere, model.shortcutsFromAnywhere)
        .navigationTitle("hubbar Studio")
        .frame(minWidth: 1080, minHeight: 720)
    }
}
