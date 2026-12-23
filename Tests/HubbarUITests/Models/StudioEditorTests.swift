import Foundation
@testable import HubbarCore
@testable import HubbarUI
import Testing

/// The studio's edits as the canvas makes them: writes go to the app and the layout, undo walks
/// both back, and a refused save changes nothing.
@MainActor
struct StudioEditorTests {
    /// A stand in for the app and the view's binding, recording what the editor writes.
    final class Target {
        var document: StudioDocument
        /// When set, the app refuses to save budgets with this reason.
        var refusal: String?
        /// The secrets of each source, as the engine keeps them.
        var secrets: [String: [String: String]] = [:]

        init(_ document: StudioDocument) {
            self.document = document
        }

        var write: StudioWrite {
            StudioWrite(
                budgets: { [self] budgets in
                    if let refusal { return refusal }
                    document.budgets = budgets
                    return nil
                },
                layout: { [self] layout in document.layout = layout },
                sources: { [self] sources, removed in
                    if let refusal { return .failure(StudioRefusal(refusal)) }
                    let (before, after) = (Set(document.sources.map(\.id)), Set(sources.map(\.id)))
                    let went = secrets.filter { !after.contains($0.key) }
                    secrets = secrets.filter { after.contains($0.key) }.merging(removed.bySource.filter { !before.contains($0.key) }) { $1 }
                    document.sources = sources
                    return .success(RemovedSecrets(went))
                }
            )
        }
    }

    private let start = StudioDocument(
        budgets: [Config.Budget(id: "main", name: "Main", steps: [.accounts(["a"])])],
        layout: .standard
    )

    private var withPool: StudioDocument {
        var next = start
        next.budgets.append(Config.Budget(id: "spare", name: "Spare", steps: [.accounts(["b"])]))
        return next
    }

    /// Applies `next` the way the canvas does, then reports the change as the view would see it.
    private func edit(_ editor: StudioEditor, _ target: Target, to next: StudioDocument, at seconds: Double) {
        let before = target.document
        editor.apply(.success(next), over: before, write: target.write)
        editor.changed(from: before, to: target.document, at: Date(timeIntervalSince1970: seconds))
    }

    @Test func anEditWritesThePoolsAndTheLayout() {
        let target = Target(start)
        let editor = StudioEditor()
        var next = withPool
        next.layout.items[0].name = "Renamed"
        #expect(editor.apply(.success(next), over: start, write: target.write) == next)
        #expect(target.document == next)
        #expect(editor.notice == nil)
    }

    /// An edit the open budget card makes (a rename, a step moved) is an undo step of its own, even
    /// right after another change; a refused one marks nothing, so the next change still joins.
    @Test func aBudgetCardEditIsAnUndoStepOfItsOwn() {
        let target = Target(start)
        let editor = StudioEditor()
        edit(editor, target, to: withPool, at: 0)
        var renamed = target.document
        renamed.budgets[0].name = "Renamed"
        editor.applyAlone(.success(renamed), over: target.document, write: target.write)
        editor.changed(from: withPool, to: target.document, at: Date(timeIntervalSince1970: 0.1))
        #expect(editor.undo(from: target.document, write: target.write))
        #expect(target.document == withPool)

        let before = target.document
        edit(editor, target, to: start, at: 0.2)
        target.refusal = "No."
        #expect(editor.applyAlone(.success(withPool), over: target.document, write: target.write) == nil)
        target.refusal = nil
        edit(editor, target, to: renamed, at: 0.3)
        #expect(editor.undo(from: target.document, write: target.write))
        #expect(target.document == before)
    }

    @Test func aRefusedWireShowsWhyAndChangesNothing() {
        let target = Target(start)
        let editor = StudioEditor()
        #expect(editor.apply(.failure(StudioRefusal("That would make a circle.")), over: start, write: target.write) == nil)
        #expect(editor.notice == "That would make a circle.")
        #expect(target.document == start)
    }

    @Test func aPoolSaveTheAppRefusesLeavesTheLayoutAlone() {
        let target = Target(start)
        target.refusal = "The config file is read only."
        let editor = StudioEditor()
        var next = withPool
        next.layout.items[0].name = "Renamed"
        #expect(editor.apply(.success(next), over: start, write: target.write) == nil)
        #expect(editor.notice == "The config file is read only.")
        #expect(target.document == start)
    }

    @Test func undoAndRedoWalkThePoolsBackAndForth() {
        let target = Target(start)
        let editor = StudioEditor()
        edit(editor, target, to: withPool, at: 0)

        #expect(editor.undo(from: editor.document(shown: target.document), write: target.write))
        editor.changed(from: withPool, to: target.document)
        #expect(target.document == start)
        #expect(editor.history.canRedo)

        #expect(editor.redo(from: editor.document(shown: target.document), write: target.write))
        editor.changed(from: start, to: target.document)
        #expect(target.document == withPool)
        // Putting a step back is not itself a new step.
        #expect(editor.history.undoStack == [start])
        #expect(!editor.history.canRedo)
    }

    /// Budgets are saved before sources. When the sources are refused the budgets go back, and when
    /// that fails too it is said, since the budgets are then not what they were.
    @Test(arguments: [nil, "The disk is full."]) func aRefusedSourcePutsTheBudgetsBackOrSaysItCouldNot(stuck: String?) throws {
        let target = Target(start), editor = StudioEditor()
        var saves = 0
        var write = target.write
        let save = write.budgets
        write.budgets = { budgets in
            saves += 1
            if saves == 2, let stuck { return stuck }
            return save(budgets)
        }
        write.sources = { _, _ in .failure(StudioRefusal("The Keychain is locked.")) }
        var next = withPool
        next.sources = [SourceConfig(id: "hub", kind: .cliProxy)]

        #expect(editor.apply(.success(next), over: start, write: write) == nil)
        #expect(saves == 2 && target.document.sources.isEmpty)
        let notice = try #require(editor.notice)
        #expect(notice.hasPrefix("The Keychain is locked."))
        #expect(notice.contains("could not be put back: The disk is full.") == (stuck != nil))
        #expect(target.document.budgets == (stuck == nil ? start : withPool).budgets)
    }

    /// Two sources with one id, one after the other: each undo and redo brings back the key of the
    /// one it brings back, also after a refusal.
    @Test func everyStepBringsBackItsOwnKeys() {
        let source = SourceConfig(id: "hub", kind: .cliProxy)
        var full = start
        full.sources = [source]
        let target = Target(full), editor = StudioEditor()
        // As the view tells it: only when something changed.
        func see(_ before: StudioDocument) { if target.document != before { editor.changed(from: before, to: target.document) } }
        func undo() -> Bool { let before = target.document; defer { see(before) }; return editor.undo(from: before, write: target.write) }
        func redo() -> Bool { let before = target.document; defer { see(before) }; return editor.redo(from: before, write: target.write) }
        target.secrets = ["hub": ["management-key": "old"]]
        editor.applyAlone(.success(start), over: full, write: target.write)
        see(full)
        #expect(target.secrets.isEmpty)
        // The new one comes in through the app, not the editor.
        target.document = full
        target.secrets = ["hub": ["management-key": "new"]]
        see(start)

        #expect(undo() && target.secrets.isEmpty)
        target.refusal = "The Keychain is locked."
        #expect(!undo() && target.secrets.isEmpty)
        target.refusal = nil
        #expect(undo() && target.secrets == ["hub": ["management-key": "old"]])
        #expect(redo() && target.secrets.isEmpty)
        #expect(redo() && target.secrets == ["hub": ["management-key": "new"]])
        #expect(undo() && undo() && target.secrets == ["hub": ["management-key": "old"]])
    }

    /// When the app refuses the budgets an undo needs, the step stays, so a later undo can retry it.
    @Test func anUndoTheAppRefusesKeepsTheStep() {
        let target = Target(start)
        let editor = StudioEditor()
        edit(editor, target, to: withPool, at: 0)
        target.refusal = "The config file is read only."

        #expect(!editor.undo(from: target.document, write: target.write))
        #expect(target.document == withPool)
        #expect(editor.history.canUndo)
        #expect(!editor.history.canRedo)
        #expect(editor.notice == "The config file is read only.")
    }

    /// A finished note and a saved view are steps of their own even a moment apart, so one Command Z
    /// takes back only the view; quick changes of the same kind still group.
    @Test func separateChangesUndoOneAtATime() {
        var noted = start
        noted.layout.canvas.notes = [CanvasNote(id: "n", text: "Plan", x: 0, y: 0)]
        var saved = noted
        saved.layout.canvas.saveView(CanvasCamera(x: 0, y: 0, zoom: 1))
        var dragged = saved
        dragged.layout.canvas.positions["source:hub"] = CanvasPoint(x: 5, y: 5)
        var draggedMore = dragged
        draggedMore.layout.canvas.positions["source:hub"] = CanvasPoint(x: 9, y: 9)

        let target = Target(start)
        let editor = StudioEditor()
        editor.separateNextChange()
        edit(editor, target, to: noted, at: 0)
        editor.separateNextChange()
        edit(editor, target, to: saved, at: 0.1)
        edit(editor, target, to: dragged, at: 0.2)
        edit(editor, target, to: draggedMore, at: 0.3)

        #expect(editor.undo(from: target.document, write: target.write))
        #expect(target.document == saved)
        #expect(editor.undo(from: target.document, write: target.write))
        #expect(target.document == noted)
        #expect(editor.undo(from: target.document, write: target.write))
        #expect(target.document == start)
    }

    /// A separate step does not take in the change right after it, and that change still groups
    /// with the quick ones that follow.
    @Test func theChangeAfterASeparateStepStartsItsOwn() {
        var history = StudioHistory()
        var first = start
        first.layout.items[0].name = "A"
        history.record(start, at: Date(timeIntervalSince1970: 0), separate: true)
        history.record(first, at: Date(timeIntervalSince1970: 0.1))
        history.record(first, at: Date(timeIntervalSince1970: 0.2))
        #expect(history.undoStack == [start, first])
    }

    @Test func nothingToUndoOrRedoDoesNothing() {
        let target = Target(start)
        let editor = StudioEditor()
        #expect(!editor.undo(from: start, write: target.write))
        #expect(!editor.redo(from: start, write: target.write))
        #expect(editor.document(shown: start) == start)
    }

    /// What went is named, with the way back beside it; what a step took back is named too.
    @Test func aRemovalAndEachStepBackSayWhatTheyDid() {
        let target = Target(withPool)
        let editor = StudioEditor()
        edit(editor, target, to: start, at: 0)
        #expect(editor.word == StudioWord(words: "Removed Spare", offer: .undo))

        _ = editor.undo(from: target.document, write: target.write)
        #expect(editor.word == StudioWord(words: "Undone: Removed Spare", offer: .redo))
        editor.changed(from: start, to: target.document)
        _ = editor.redo(from: target.document, write: target.write)
        #expect(editor.word == StudioWord(words: "Redone: Removed Spare", offer: .undo))
        editor.changed(from: withPool, to: target.document)

        // A small change can be seen, and says nothing.
        var renamed = target.document
        renamed.budgets[0].name = "Other"
        edit(editor, target, to: renamed, at: 9)
        #expect(editor.word == nil)
    }

    /// A refused edit leaves nothing behind for the next change to say.
    @Test func aRefusedEditLeavesNoWords() {
        let target = Target(start)
        let editor = StudioEditor()
        target.refusal = "No."
        #expect(editor.applyAlone(.success(withPool), over: start, write: target.write) == nil)
        #expect(editor.word == nil)
        #expect(editor.notice == "No.")
    }
}
