import HubbarCore
import HubbarUI
import SwiftUI

/// The unified hubbar Studio window: one infinite canvas where every Source, Pool, Menu Bar Item,
/// Multi-Column/Swipeable Menu, and Hover Panel sits together with live wires and inline settings.
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ForEach([model.layoutProblem, model.poolProblem].compactMap(\.self), id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(8)
            }
            InfiniteCanvasStudio(
                layout: $model.layout,
                content: model.content,
                configuredBudgets: model.budgets,
                actions: StudioActions(
                    upsertSource: { source, secrets in model.upsertSource(source, secrets: secrets) },
                    deleteSource: { id in model.deleteSource(id) },
                    renamePool: { pool, name, short in model.rename(pool, name: name, short: short) },
                    replaceBudgets: { budgets in model.replaceBudgets(budgets) },
                    reorderPools: { ids in model.reorderPools(ids) },
                    reorderAccounts: { ids in model.reorderAccounts(ids) },
                    addCreditTopUp: { sourceID, dollars, note in model.addCreditTopUp(sourceID: sourceID, dollars: dollars, note: note) },
                    syncNow: { model.syncHistoryNow() },
                    testSource: { source, secrets in await model.testSource(source, secrets: secrets) }
                )
            )
        }
        .navigationTitle("hubbar Studio")
        .frame(minWidth: 1080, minHeight: 720)
    }
}
