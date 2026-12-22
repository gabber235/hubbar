import AppKit
import HubbarCore
import HubbarSample
import HubbarStage

/// The main account, then the spare, whose forecast is the sample's.
private let claude = Config.Budget(id: "claude", name: "Claude", steps: [.accounts(["b"]), .accounts(["a"])])

/// A budget card opened in place, its stack changed, its name and note typed with a real keyboard.
let budget = Play(name: "budget", stage: { StudioStage(budgets: [claude]) }) { play in
    let stage = play.stage
    let card: Query = "pool:claude"
    @MainActor func steps() -> [Config.Budget.Step]? { play.stage.budgets.first?.steps }

    try await play.click(card)
    try await play.check("clicking a budget opens it in place and changes nothing") {
        play.screen.shows("budget-name") && stage.budgets == [claude]
    }

    try await play.click(.words("Add to the stack"), in: card)
    try await play.click("add:openrouter")
    try await play.check("adding OpenRouter ends the budget in its credits") {
        steps() == [.accounts(["b"]), .accounts(["a"]), .credits("openrouter")]
    }
    try await play.click(.help("Use earlier"), in: "step:1")
    try await play.check("the second step's up button uses it first") {
        steps() == [.accounts(["a"]), .accounts(["b"]), .credits("openrouter")]
    }

    let saves = stage.budgetSaves
    try await play.click("budget-name", times: 2)
    try await play.type("Anthropic")
    try await play.press(.enter)
    try await play.check("a typed name saves once, when typing ends") {
        stage.budgets.first?.name == "Anthropic" && stage.budgetSaves == saves + 1
    }
    try await play.press(.letter("z"), .command)
    try await play.check("Command Z takes back the name and nothing before it") {
        stage.budgets.first?.name == "Claude" && steps() == [.accounts(["a"]), .accounts(["b"]), .credits("openrouter")]
    }

    try await play.click(.words("Notes"), in: card)
    try await play.click("budget-note")
    let noted = stage.budgetSaves
    try await play.type("Shared with the team")
    try await play.click(.words("Stack"), in: card)
    try await play.check("a typed note saves once, when its tab is left") {
        stage.budgets.first?.note == "Shared with the team" && stage.budgetSaves == noted + 1
    }

    try await play.press(.escape)
    try await play.check("Escape closes the budget") { !play.screen.shows("budget-name") }
}
