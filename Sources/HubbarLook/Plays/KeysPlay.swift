import AppKit
import HubbarCore
import HubbarSample
import HubbarStage

/// The studio from start to end without a pointer: go to a budget, rename it, remove it, take that
/// back, add a block, and look up the shortcuts. Every key waits its turn in the app's own queue.
let keys = Play(name: "keys", stage: { StudioStage() }) { play in
    let stage = play.stage
    @MainActor func picked() -> [String] { play.screen.root.all.filter(\.isSelected).compactMap(\.identifier) }

    try await play.press(.right)
    try await play.press(.right)
    try await play.check("the arrows go from box to box") { picked() == ["pool:claude"] }

    try await play.press(.enter, .shift, thenAtOnce: "Work".map { .letter($0) } + [.enter])
    try await play.check("Shift Return renames it, with keys typed at once") { stage.budgets.first?.name == "Work" }
    // Closes the editor; the budget stays picked.
    try await play.press(.escape)

    let budgets = stage.budgets
    try await play.press(.delete)
    try await play.check("Delete removes it") { stage.budgets.count == budgets.count - 1 }
    try await play.press(.letter("z"), .command)
    try await play.check("Command Z brings it back") { stage.budgets == budgets }

    try await play.press(.right)
    try await play.check("the next arrow reaches the menu") { picked() == ["item:main"] }
    let count = stage.layout.items[0].columns[0].blocks.count
    try await play.press(.letter("b"), .command, thenAtOnce: "resets".map { .letter($0) } + [.enter])
    try await play.check("Command B, a word and Return add a block") { stage.layout.items[0].columns[0].blocks.count == count + 1 }
    try await play.press(.up, .option)
    try await play.press(.escape)

    try await play.press(.letter("?"), .shift)
    try await play.check("the question mark shows every shortcut") { play.screen.shows("shortcuts") }
    try await play.press(.escape)
    try await play.check("Escape closes them") { !play.screen.shows("shortcuts") }
}
