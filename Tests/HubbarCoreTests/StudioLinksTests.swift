import Foundation
import Testing
@testable import HubbarCore

/// The wire rules of the studio canvas: every wire stands for a setting, drawing one changes it,
/// removing one changes it back, and a wire that makes no sense is refused with a reason.
struct StudioLinksTests {
    private func account(_ id: String, source: String, provider: Provider = .claude) -> Account {
        Account(id: AccountID(rawValue: id), provider: provider, label: "\(id)@example.com", status: .active, requestsServed: 0, recentRequests: [], sourceID: source)
    }

    private var world: StudioWorld {
        StudioWorld(
            sources: [
                .cliProxy(id: "hub", url: URL(string: "https://hub.example.net")!),
                .antigravity(id: "agy"),
                SourceConfig(id: "mac", kind: .machine, name: "Mac", options: ["url": "http://mac:9410"]),
                SourceConfig(id: "or", kind: .cloudCredits, name: "OpenRouter", options: ["provider": "openrouter"]),
            ],
            accounts: [account("a", source: "hub"), account("b", source: "hub"), account("g", source: "agy")],
            inUsePoolID: "main"
        )
    }

    /// Pool "main" holds the hub's accounts; the Antigravity account sits in a pool of its own.
    /// The menu shows nothing about pools so no wire is locked.
    private var document: StudioDocument {
        StudioDocument(
            budgets: [Config.Budget(id: "main", name: "Main", steps: [.accounts(["a", "b"])])],
            layout: Layout(items: [MenuBarEntry(id: "bar", name: "Bar", columns: [MenuColumn(id: "c1")])],
                           hoverPanels: [HoverPanelLayout(id: "h", name: "Details")])
        )
    }

    private func connect(_ from: StudioNode, _ to: StudioNode, in doc: StudioDocument? = nil) throws -> StudioDocument {
        try StudioLinks.connect(from, to: to, in: doc ?? document, world: world).get()
    }

    @Test func `an item gets a wire to a panel only for what its rows are about`() {
        func panels(_ blocks: [Block]) -> [StudioLink] {
            var doc = document
            doc.layout.hoverPanels = [HoverPanelLayout(id: "h", name: "Budget details", trigger: .pool)]
            doc.layout.items = [MenuBarEntry(id: "bar", name: "Bar", columns: [MenuColumn(id: "c1", blocks: blocks)])]
            return StudioLinks.links(in: doc, world: world).filter { $0.kind == .hover }
        }
        #expect(panels([Block(each: .budget)]).count == 1)
        #expect(panels([Block(each: .machine)]).isEmpty)
        // Machines alone, without a list: no row to point at, so nothing opens.
        #expect(panels([Block(.cpu, about: .machine("mac"))]).isEmpty)
    }

    private func refusal(_ from: StudioNode, _ to: StudioNode) -> String? {
        if case let .failure(refusal) = StudioLinks.connect(from, to: to, in: document, world: world) { return refusal.message }
        return nil
    }

    private func steps(_ budget: String, in doc: StudioDocument) -> [Config.Budget.Step]? {
        doc.budgets.first { $0.id == budget }?.steps
    }

    private func link(_ from: StudioNode, _ to: StudioNode, in doc: StudioDocument) -> StudioLink? {
        StudioLinks.links(in: doc, world: world).first { $0.from == from && $0.to == to }
    }

    @Test func sourceToPoolMovesTheSourcesAccountsIntoThatPool() throws {
        let doc = try connect(.source("agy"), .pool("main"))
        #expect(steps("main", in: doc) == [.accounts(["a", "b", "g"])])
        #expect(link(.source("agy"), .pool("main"), in: doc) != nil)
        // The account's own pool is gone once a pool names it.
        #expect(!Pool.resolve(budgets: doc.budgets, accounts: world.accounts).contains { $0.id == "g" })
    }

    @Test func accountsAlreadyInAnotherPoolStayThere() {
        // The hub's accounts already sit in "main", so linking the hub to the Antigravity
        // account's own pool moves nothing and says so.
        guard case let .failure(refusal) = StudioLinks.connect(.source("hub"), to: .pool("g"), in: document, world: world) else {
            Issue.record("accounts were pulled out of the pool a person put them in")
            return
        }
        #expect(refusal.message.contains("already in other budgets"))
    }

    @Test func aPoolOnlyGathersAccountsOfItsOwnProvider() throws {
        var mixed = world
        mixed.accounts.append(account("x", source: "hub", provider: .codex))
        mixed.accounts.append(account("y", source: "hub", provider: .codex))
        // Linking the hub to codex account x's own pool gathers the other Codex account, not the
        // Claude ones.
        let doc = try StudioLinks.connect(.source("hub"), to: .pool("x"), in: document, world: mixed).get()
        #expect(steps("x", in: doc) == [.accounts(["x", "y"])])
        #expect(steps("main", in: doc) == [.accounts(["a", "b"])])
        // Drawing it again changes nothing.
        #expect(try StudioLinks.connect(.source("hub"), to: .pool("x"), in: doc, world: mixed).get() == doc)
    }

    @Test func anEmptyPoolRefusesASourceWithMixedProviders() throws {
        var mixed = world
        mixed.accounts.append(account("x", source: "hub", provider: .codex))
        var doc = document
        doc.budgets.append(Config.Budget(id: "empty", name: "Empty", steps: [.accounts([])]))
        doc.budgets[0].steps = [.accounts([])]
        guard case let .failure(refusal) = StudioLinks.connect(.source("hub"), to: .pool("empty"), in: doc, world: mixed) else {
            Issue.record("Claude and Codex accounts were put in one pool")
            return
        }
        #expect(refusal.message.contains("more than one provider"))
    }

    @Test func machineBlocksWithNoMachinePickedLinkTheFirstMachine() throws {
        var doc = document
        doc.layout.items[0].columns[0].blocks = [Block(.cpu, about: .follow(.machine))]
        let wire = try #require(link(.source("mac"), .item("bar"), in: doc))
        #expect(wire.locked?.contains("first machine") == true)
        #expect(link(.pool("main"), .item("bar"), in: doc) == nil)
    }

    @Test func removingTheSourceToPoolWireTakesTheAccountsOutAgain() throws {
        let joined = try connect(.source("agy"), .pool("main"))
        let wire = try #require(link(.source("agy"), .pool("main"), in: joined))
        let undone = try StudioLinks.disconnect(wire, in: joined, world: world).get()
        #expect(undone.budgets == document.budgets)
    }

    @Test func anAccountsOwnPoolCannotLoseItsOnlySource() throws {
        let wire = try #require(link(.source("agy"), .pool("g"), in: document))
        #expect(throws: StudioRefusal.self) { try StudioLinks.disconnect(wire, in: document, world: world).get() }
    }

    @Test func poolToPoolSetsAndClearsOverflow() throws {
        let doc = try connect(.pool("main"), .pool("g"))
        // The overflow is the budget's last step; the account's own pool becomes a budget to name.
        #expect(steps("main", in: doc) == [.accounts(["a", "b"]), .budget("g")])
        #expect(steps("g", in: doc) == [.accounts(["g"])])
        let wire = try #require(link(.pool("main"), .pool("g"), in: doc))
        #expect(wire.kind == .overflow)
        let cleared = try StudioLinks.disconnect(wire, in: doc, world: world).get()
        #expect(steps("main", in: cleared) == [.accounts(["a", "b"])])
    }

    /// An overflow wire from a budget's last pool replaces the budget it hands over to and keeps
    /// the steps before; unlinking it takes that last step off again.
    @Test func anOverflowWireWritesTheTrailingBudgetStep() throws {
        var start = document
        start.budgets = [
            Config.Budget(id: "main", name: "Main", steps: [.accounts(["a"]), .accounts(["b"]), .budget("old")]),
            Config.Budget(id: "old", name: "Old", steps: [.accounts([])]),
            Config.Budget(id: "g", name: "Gemini", steps: [.accounts(["g"])]),
        ]
        let doc = try connect(.pool("main/2"), .pool("g"), in: start)
        #expect(steps("main", in: doc) == [.accounts(["a"]), .accounts(["b"]), .budget("g")])
        let wire = try #require(link(.pool("main/2"), .pool("g"), in: doc))
        let cleared = try StudioLinks.disconnect(wire, in: doc, world: world).get()
        #expect(steps("main", in: cleared) == [.accounts(["a"]), .accounts(["b"])])
        // The wire between a budget's own steps is the budget itself, not an overflow to remove.
        let inner = try #require(link(.pool("main"), .pool("main/2"), in: doc))
        #expect(throws: StudioRefusal.self) { try StudioLinks.disconnect(inner, in: doc, world: world).get() }
    }

    @Test func aBudgetEndingInCreditsRefusesAnOverflowWire() throws {
        var start = document
        start.budgets = [Config.Budget(id: "main", name: "Main", steps: [.accounts(["a", "b"]), .credits("or")])]
        for from in ["main", "main/2"] {
            guard case let .failure(refusal) = StudioLinks.connect(.pool(from), to: .pool("g"), in: start, world: world) else {
                Issue.record("a budget ending in credits took an overflow")
                continue
            }
            #expect(refusal.message.contains("credits"))
        }
    }

    @Test func overflowThatWouldLoopIsRefused() throws {
        let doc = try connect(.pool("main"), .pool("g"))
        let result = StudioLinks.connect(.pool("g"), to: .pool("main"), in: doc, world: world)
        guard case let .failure(refusal) = result else {
            Issue.record("a loop was accepted")
            return
        }
        #expect(refusal.message.contains("circle"))
    }

    @Test func poolToItemAddsAnOutlookBlockForThatPoolOnce() throws {
        let doc = try connect(.pool("main"), .item("bar"))
        let blocks = doc.layout.items[0].columns[0].blocks
        #expect(blocks.flatMap(\.shows) == [.init(.outlook)])
        #expect(blocks.first?.subject == .pool("main"))
        // Drawing the same wire again adds nothing.
        #expect(try connect(.pool("main"), .item("bar"), in: doc) == doc)

        let wire = try #require(link(.pool("main"), .item("bar"), in: doc))
        let removed = try StudioLinks.disconnect(wire, in: doc, world: world).get()
        #expect(removed.layout == document.layout)
    }

    @Test func machineAndCreditSourcesLinkStraightToAMenu() throws {
        let doc = try connect(.source("or"), .item("bar"), in: connect(.source("mac"), .item("bar")))
        let blocks = doc.layout.items[0].columns[0].blocks
        #expect(blocks.flatMap(\.shows) == [.init(.cpu), .init(.balance)])
        #expect(blocks.map(\.subject) == [.machine("mac"), .creditAccount("or")])
        #expect(link(.source("mac"), .item("bar"), in: doc) != nil)
    }

    @Test func itemToHoverSetsAndClearsThePanel() throws {
        var start = document
        start.layout.hoverPanels.append(HoverPanelLayout(id: "h2", name: "Other"))
        let doc = try connect(.item("bar"), .hover("h2"), in: start)
        #expect(doc.layout.items[0].defaultHoverID == "h2")
        let wire = try #require(link(.item("bar"), .hover("h2"), in: doc))
        #expect(wire.locked == nil)
        let cleared = try StudioLinks.disconnect(wire, in: doc, world: world).get()
        #expect(cleared.layout.items[0].defaultHoverID == nil)
        #expect(link(.item("bar"), .hover("h2"), in: cleared) == nil)
    }

    /// The rows of an item with no panel linked still open the first panel, so that wire shows, locked.
    @Test func theFallbackHoverPanelShowsAsALockedWire() throws {
        var doc = document
        doc.layout.items[0].columns[0].blocks = [Block(each: .budget)]
        let wire = try #require(link(.item("bar"), .hover("h"), in: doc))
        #expect(wire.locked != nil)
        #expect(throws: StudioRefusal.self) { try StudioLinks.disconnect(wire, in: doc, world: world).get() }
    }

    /// A block can open its own hover panel; unlinking that panel takes the option off the block.
    @Test func unlinkingAPanelABlockOpensClearsTheBlock() throws {
        var doc = document
        doc.layout.hoverPanels.append(HoverPanelLayout(id: "h2", name: "Other"))
        doc.layout.items[0].columns[0].blocks = [Block(shows: [.init(.outlook)], subject: .inUse, hoverPanelID: "h2")]
        let wire = try #require(link(.item("bar"), .hover("h2"), in: doc))
        let cleared = try StudioLinks.disconnect(wire, in: doc, world: world).get()
        #expect(cleared.layout.items[0].columns[0].blocks[0].hoverPanelID == nil)
    }

    /// A credit block with no provider picked shows the first one, so that wire is locked.
    @Test func creditBlocksWithNoProviderPickedLinkTheFirstProvider() throws {
        var doc = document
        doc.layout.items[0].columns[0].blocks = [Block(.balance, about: .follow(.credit))]
        let wire = try #require(link(.source("or"), .item("bar"), in: doc))
        #expect(wire.locked?.contains("first credit provider") == true)
    }

    /// A block with none picked shows the first machine or account that has a reading, so its wire
    /// starts there and not at the first one in the settings.
    @Test func blocksWithNonePickedLinkTheOneTheyShow() {
        var twins = world
        twins.sources += [
            SourceConfig(id: "linux", kind: .machine, name: "Linux", options: ["url": "http://linux:9410"]),
            SourceConfig(id: "ant", kind: .cloudCredits, name: "Anthropic", options: ["provider": "anthropic"]),
        ]
        twins.firstMachineID = "linux"
        twins.firstCreditID = "ant"
        var doc = document
        doc.layout.items[0].columns[0].blocks = [Block(.memory, about: .follow(.machine)), Block(.burn, about: .follow(.credit))]
        let wires = StudioLinks.links(in: doc, world: twins).filter { $0.kind == .shows }
        #expect(Set(wires.map(\.from)) == [.source("linux"), .source("ant")])
    }

    @Test func unlinkingACreditSourceRemovesItsBlocks() throws {
        let doc = try connect(.source("or"), .item("bar"))
        let wire = try #require(link(.source("or"), .item("bar"), in: doc))
        let cleared = try StudioLinks.disconnect(wire, in: doc, world: world).get()
        #expect(cleared.layout.items[0].columns[0].blocks.isEmpty)
    }

    /// A credits step is a wire like the accounts are: drawn, seen and removed on the canvas.
    @Test func aCreditSourceWiredToABudgetIsItsLastStep() throws {
        let doc = try connect(.source("or"), .pool("main"))
        #expect(steps("main", in: doc) == [.accounts(["a", "b"]), .credits("or")])
        let wires = StudioCanvas.links(in: doc, world: world)
        let wire = try #require(wires.first { $0.from == .source("or") })
        #expect(wire == StudioLink(from: .source("or"), to: .pool("main"), kind: .credits))
        #expect(try StudioCanvas.disconnect(wire, in: doc, world: world).get() == document)
        #expect(try connect(.source("or"), .pool("main"), in: doc) == doc)
    }

    @Test func creditsMakeABudgetOfALoneAccount() throws {
        let doc = try connect(.source("or"), .pool("g"))
        #expect(steps("g", in: doc) == [.accounts(["g"]), .credits("or")])
    }

    @Test func aBudgetThatAlreadyEndsRefusesCredits() throws {
        var other = world
        other.sources.append(SourceConfig(id: "ant", kind: .cloudCredits, name: "Anthropic", options: ["provider": "anthropic"]))
        for (last, word) in [(Config.Budget.Step.credits("ant"), "other credits"), (.budget("g"), "another budget")] {
            var start = document
            start.budgets[0].steps.append(last)
            guard case let .failure(refusal) = StudioLinks.connect(.source("or"), to: .pool("main"), in: start, world: other) else {
                Issue.record("a budget that ends took credits after its end")
                continue
            }
            #expect(refusal.message.contains(word))
        }
    }

    /// Wires that name a source, pool or item that is gone, or a source with nothing to gather, are
    /// refused rather than half applied.
    @Test func wiresToThingsThatAreMissingOrEmptyAreRefused() {
        let empty = StudioWorld(sources: world.sources, accounts: [], inUsePoolID: nil)
        guard case let .failure(noAccounts) = StudioLinks.connect(.source("hub"), to: .pool("main"), in: document, world: empty) else {
            Issue.record("a source with no accounts linked to a pool")
            return
        }
        #expect(noAccounts.message.contains("no accounts yet"))

        // "x" is a Codex account in a pool of its own; the Antigravity source only has Claude accounts.
        let codex = StudioWorld(sources: world.sources, accounts: [account("x", source: "hub", provider: .codex), account("g", source: "agy")])
        guard case let .failure(otherProvider) = StudioLinks.connect(.source("agy"), to: .pool("x"), in: document, world: codex) else {
            Issue.record("a source joined a pool of another provider")
            return
        }
        #expect(otherProvider.message.contains("this budget's provider"))

        #expect(refusal(.pool("main"), .pool("gone")) == "That budget no longer exists.")
        #expect(refusal(.pool("main"), .item("gone")) == "That menu bar item no longer exists.")
        #expect(refusal(.item("gone"), .hover("h")) == "That menu bar item no longer exists.")
        let missingItem = StudioLink(from: .pool("main"), to: .item("gone"), kind: .shows)
        #expect(throws: StudioRefusal.self) { try StudioLinks.disconnect(missingItem, in: document, world: world).get() }
        let missingHover = StudioLink(from: .item("gone"), to: .hover("h"), kind: .hover)
        #expect(throws: StudioRefusal.self) { try StudioLinks.disconnect(missingHover, in: document, world: world).get() }
        let nonsense = StudioLink(from: .hover("h"), to: .pool("main"), kind: .overflow)
        #expect(throws: StudioRefusal.self) { try StudioLinks.disconnect(nonsense, in: document, world: world).get() }
    }

    @Test func wiresThatMakeNoSenseAreRefusedWithAReason() {
        #expect(refusal(.source("mac"), .pool("main"))?.contains("no accounts for a budget") == true)
        #expect(refusal(.source("hub"), .item("bar"))?.contains("through a budget") == true)
        #expect(refusal(.pool("main"), .pool("main")) != nil)
        #expect(refusal(.hover("h"), .item("bar")) != nil)
        #expect(refusal(.pool("main"), .source("hub")) != nil)
        #expect(refusal(.pool("main"), .hover("h")) != nil)
        #expect(refusal(.item("bar"), .pool("main")) != nil)
    }

    @Test func aBlockShowingEveryPoolLocksThoseWiresWithAReason() throws {
        var doc = document
        doc.layout.items[0].columns[0].blocks = [Block(each: .budget, width: .wide)]
        let wire = try #require(link(.pool("main"), .item("bar"), in: doc))
        #expect(wire.locked?.contains("The Budgets block") == true)
        #expect(throws: StudioRefusal.self) { try StudioLinks.disconnect(wire, in: doc, world: world).get() }
    }

    @Test func aBlockFollowingThePoolInUseLocksOnlyThatPool() throws {
        var doc = document
        doc.layout.items[0].menuBar = [Block(.used, width: .compact)]
        #expect(link(.pool("main"), .item("bar"), in: doc)?.locked != nil)
        #expect(link(.pool("g"), .item("bar"), in: doc) == nil)
    }

    @Test func canvasIDsRoundTrip() {
        for node in [StudioNode.source("a:b"), .pool("p"), .item("i"), .hover("h")] {
            #expect(StudioNode(id: node.id) == node)
        }
        #expect(StudioNode(id: "pool:") == nil)
        #expect(StudioNode(id: "wire:x") == nil)
    }
}

struct StudioHistoryTests {
    private func doc(_ name: String) -> StudioDocument {
        StudioDocument(budgets: [Config.Budget(id: "p", name: name, steps: [.accounts([])])], layout: .standard)
    }

    @Test func undoAndRedoWalkBackAndForth() {
        var history = StudioHistory(coalesce: 0)
        let t = Date(timeIntervalSince1970: 0)
        history.record(doc("A"), at: t)
        history.record(doc("B"), at: t.addingTimeInterval(1))
        #expect(history.undo(from: doc("C")) == doc("B"))
        #expect(history.undo(from: doc("B")) == doc("A"))
        #expect(history.undo(from: doc("A")) == nil)
        #expect(history.redo(from: doc("A")) == doc("B"))
        #expect(history.redo(from: doc("B")) == doc("C"))
        #expect(!history.canRedo)
    }

    @Test func quickChangesCollapseIntoOneStep() {
        var history = StudioHistory(coalesce: 0.8)
        let t = Date(timeIntervalSince1970: 0)
        history.record(doc("A"), at: t)
        history.record(doc("Ab"), at: t.addingTimeInterval(0.2))
        history.record(doc("Abc"), at: t.addingTimeInterval(0.4))
        #expect(history.undoStack == [doc("A")])
        history.record(doc("Abcd"), at: t.addingTimeInterval(2))
        #expect(history.undoStack.count == 2)
    }

    /// Two edits that end where they began leave a step equal to now; undo skips it.
    @Test func undoSkipsStepsThatChangeNothing() {
        var history = StudioHistory(coalesce: 0)
        let t = Date(timeIntervalSince1970: 0)
        history.record(doc("A"), at: t)
        history.record(doc("B"), at: t.addingTimeInterval(1))
        #expect(history.undo(from: doc("B")) == doc("A"))
    }

    @Test func aNewChangeDropsTheRedoSteps() {
        var history = StudioHistory(coalesce: 0)
        let t = Date(timeIntervalSince1970: 0)
        history.record(doc("A"), at: t)
        _ = history.undo(from: doc("B"))
        #expect(history.canRedo)
        history.record(doc("A"), at: t.addingTimeInterval(1))
        #expect(!history.canRedo)
    }
}
