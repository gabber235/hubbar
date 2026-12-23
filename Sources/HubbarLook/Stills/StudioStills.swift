import HubbarCore
import HubbarSample
import HubbarStage
import HubbarUI
import SwiftUI

/// Every metric's settings at full length on both surfaces, and every look a metric offers, drawn
/// as the block draws it.
let inspectorStills: [Still] = [Surface.menu, .menuBar].flatMap { surface in
    (LookSheet.blocks + Block.Topic.allCases.map { Block(id: "\($0.rawValue)-each", each: $0) }).map { block in
        Still("inspector/\(surface.rawValue)-\(block.id)") {
            var block = block
            block.width = surface == .menuBar ? .regular : .wide
            return InspectorStill(block: block, on: surface, content: Sample.live)
        }
    } + LookSheet.blocks.filter { LookSheet.hasLooks($0, on: surface) }.map { block in
        Still("looks/\(surface.rawValue)-\(block.id)") { LookSheet(block: block, on: surface, content: Sample.live) }
    }
}

/// The studio with nothing selected, with each kind of thing selected, and with each panel open.
let studioStills: [Still] = [
    Still("studio-canvas") { studio() },
    Still("studio-inspector-menu-item") { studio(selection: .menuItem("main")) },
    Still("studio-inspector-pool") { studio(selection: .pool("claude")) },
    // An account in no budget: its panel's one action makes it a budget.
    Still("studio-inspector-lone-account") { studio(selection: .pool("c")) },
    Still("studio-inspector-source") { studio(selection: .source("openrouter")) },
    Still("studio-inspector-source-anthropic") { studio(selection: .source("anthropic-credits")) },
    Still("studio-inspector-hover") { studio(selection: .hoverPanel("pool-default")) },
    Still("studio-inspector-block-pools") { studio(selection: .block("menu-pools")) },
    Still("studio-inspector-block-accounts") { studio(selection: .block("menu-accounts")) },
    Still("studio-inspector-link") { studio(selection: .link("source:hub->pool:claude")) },
    Still("studio-inspector-link-locked") { studio(selection: .link("pool:claude-spare->item:main")) },
    Still("studio-add-block") { studio(palettePlace: .toolbar) },
    // A menu's column being edited: its plus lines, its menu button and the ghost column.
    Still("studio-menu-column") { studio(activeTarget: .column(itemID: "main", columnID: "col-1")) },
    Still("studio-add-menu") { studio(addMenuPlace: .toolbar) },
    Still("studio-find") { studio(commandsOpen: true) },
    // Every shortcut, and three boxes picked together.
    Still("studio-shortcuts") { studio(shortcutsOpen: true) },
    Still("studio-several-picked") { studio(picked: [.source("hub"), .source("openrouter"), .pool("claude")]) },
    // First run: an empty studio with its starting points.
    Still("studio-first-run") {
        var empty = Sample.live
        empty.sources = []
        return InfiniteCanvasStudio(layout: .constant(.standard), content: empty, actions: actions, thisMac: "Mac Studio")
            .frame(width: StudioStage.size.width, height: StudioStage.size.height)
    },
    // The smallest window, with an editor open.
    Still("studio-small-window") { studio(selection: .source("openrouter"), size: CGSize(width: 760, height: 520)) },
    Still("studio-contrast", contrast: true) { studio(selection: .link("source:hub->pool:claude")) },
    // Names as long as people make them, a budget that ends in credits, and areas and notes.
    Still("studio-long-names") { longNames(selection: nil) },
    Still("studio-budget-credits") { longNames(selection: .pool("claude-spare")) },
]

private func longNames(selection: StudioSelection?) -> some View {
    var budgets = Sample.budgets
    budgets[0].name = "Everything for the big client project"
    budgets[1].steps.append(.credits("openrouter"))
    var content = withProblem
    content.sources[0].name = "The shared hub in the office cupboard"
    content.pools = Pool.resolve(budgets: budgets, accounts: content.accounts)
    var layout = Sample.live.layout
    layout.items[0].name = "Everything I look at during the day"
    layout.hoverPanels[0].name = "What a budget did over the past weeks"
    place(&layout, content: content, budgets: budgets)
    layout.canvas.areas = [CanvasArea(id: "area", title: "Where the numbers come from", x: 30, y: 10, width: 310, height: 900, tint: .indigo)]
    layout.canvas.notes = [CanvasNote(id: "note", text: "Ask for a bigger plan in January.", x: 440, y: 760)]
    return InfiniteCanvasStudio(layout: .constant(layout), content: content, configuredBudgets: budgets, actions: actions, selection: selection)
        .frame(width: StudioStage.size.width, height: StudioStage.size.height)
}

private func studio(
    selection: StudioSelection? = nil, activeTarget: SurfaceTarget? = nil, palettePlace: StudioBlockPalettePlace? = nil,
    addMenuPlace: StudioAddMenuPlace? = nil, commandsOpen: Bool = false, shortcutsOpen: Bool = false, picked: [StudioSelection] = [],
    size: CGSize = StudioStage.size
) -> some View {
    InfiniteCanvasStudio(
        layout: .constant(arranged), content: withProblem, configuredBudgets: Sample.budgets, actions: actions,
        selection: selection, activeTarget: activeTarget, palettePlace: palettePlace, addMenuPlace: addMenuPlace, commandsOpen: commandsOpen,
        shortcutsOpen: shortcutsOpen, picked: picked
    )
    .frame(width: size.width, height: size.height)
}

private let actions = StudioActions(reorderPools: { _ in }, reorderAccounts: { _ in })

/// The sample with one more source, which can't be read.
private let withProblem: MenuContent = {
    var content = Sample.live
    content.sources.append(SourceConfig(id: "anthropic-credits", kind: .cloudCredits, name: "Anthropic", options: ["provider": "anthropic"]))
    content.sourceHealth["anthropic-credits"] = .failed("Anthropic Cost Reports require an Admin API key (sk-ant-admin...).")
    return content
}()

/// Two columns, with every box where Arrange puts it.
private let arranged: HubbarCore.Layout = {
    var layout = Sample.live.layout
    // A list of accounts beside the budgets, which the standard menu folds into one.
    layout.menu.append(Block(id: "menu-accounts", each: .account))
    _ = layout.addColumn(to: "main", title: "Providers", width: 320)
    place(&layout, content: withProblem, budgets: Sample.budgets)
    return layout
}()

private func place(_ layout: inout HubbarCore.Layout, content: MenuContent, budgets: [Config.Budget]) {
    let world = StudioWorld(sources: content.sources, accounts: content.accounts, inUsePoolID: content.pool(.inUse)?.id)
    layout.canvas.replacePositions(with: StudioGraph.arrangedPositions(
        sources: content.sources,
        pools: StudioCanvas.cardPools(content.pools, budgets: budgets),
        budgets: budgets,
        items: layout.items,
        hoverPanels: layout.hoverPanels,
        links: StudioCanvas.links(in: StudioDocument(budgets: budgets, layout: layout), world: world)
    ).positions)
}
