import AppKit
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
                layout: { [self] layout in document.layout = layout }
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

    /// Command Z undoes, Shift Command Z redoes, and Escape alone closes what is open.
    @Test func commandZUndoesAndShiftCommandZRedoes() throws {
        func key(_ characters: String, _ flags: NSEvent.ModifierFlags, code: UInt16 = 6) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code
            ))
        }
        #expect(StudioUndoKey(try key("z", .command)) == .undo)
        #expect(StudioUndoKey(try key("Z", [.command, .shift])) == .redo)
        #expect(StudioUndoKey(try key("z", [])) == nil)
        #expect(StudioUndoKey(try key("z", [.command, .option])) == nil)
        #expect(StudioUndoKey(try key("x", .command)) == nil)
        #expect(StudioUndoKey(try key("\u{1b}", [], code: 53)) == .close)
        #expect(StudioUndoKey(try key("\u{1b}", .command, code: 53)) == nil)
        #expect(StudioUndoKey(try key("k", .command)) == .find)
        #expect(StudioUndoKey(try key("n", .command)) == .add)
        #expect(StudioUndoKey(try key("k", [])) == nil)
        for (typed, flags, meant) in [
            ("+", [.command, .shift], .zoomIn), ("=", .command, .zoomIn), ("-", .command, .zoomOut),
            ("0", .command, .fullSize), ("1", .command, .everything), ("2", .command, .selection),
        ] as [(String, NSEvent.ModifierFlags, StudioUndoKey)] {
            #expect(StudioUndoKey(try key(typed, flags)) == meant)
            #expect(StudioUndoKey(try key(typed, [])) == nil)
        }
        #expect(StudioUndoKey(try key("\u{7f}", [], code: 51)) == .delete)
        #expect(StudioUndoKey(try key("\u{7f}", .command, code: 51)) == nil)
        #expect(StudioUndoKey(try key("n", [.command, .shift])) == nil)
    }
}
