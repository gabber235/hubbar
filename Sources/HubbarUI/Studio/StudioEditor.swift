import AppKit
import HubbarCore
import Observation

/// Where the studio's edits land: the budgets go to the app (which may refuse them), the layout to
/// the view's binding.
struct StudioWrite {
    /// Saves the budgets; returns why it could not, or nil when it did.
    var budgets: ([Config.Budget]) -> String?
    var layout: (HubbarCore.Layout) -> Void
}

/// The studio's edits outside the view: wire edits, undo and redo, and the notice that says why an
/// edit did not happen. One object, so an action closure from an earlier render (a key monitor, a
/// drag) still reaches the same history the toolbar reads.
@MainActor @Observable
final class StudioEditor {
    private(set) var history = StudioHistory()
    /// Why the last edit could not happen, shown until the next canvas action.
    var notice: String?
    /// The document as of the latest change, for closures from an earlier render whose own inputs
    /// are stale.
    private(set) var latest: StudioDocument?
    /// The document undo or redo is putting back, so that change is not recorded as a new step.
    private var putting: StudioDocument?
    /// Whether the next change is a step of its own (`separateNextChange`).
    private var nextIsSeparate = false

    init(history: StudioHistory = StudioHistory()) {
        self.history = history
    }

    /// What the studio edits right now, given the document the view shows.
    func document(shown: StudioDocument) -> StudioDocument {
        latest ?? shown
    }

    /// Makes the next change its own undo step, for a finished edit or a single action. Call it
    /// only right before a write that changes the document, so it never lingers onto a later change.
    func separateNextChange() {
        nextIsSeparate = true
    }

    /// Records a change the view saw, unless undo or redo made it.
    func changed(from old: StudioDocument, to new: StudioDocument, at now: Date = Date()) {
        latest = new
        let separate = nextIsSeparate
        nextIsSeparate = false
        if new == putting {
            putting = nil
            return
        }
        history.record(old, at: now, separate: separate)
    }

    /// Applies a wire edit and returns the edited document, or notes why it did not happen.
    @discardableResult
    func apply(_ result: Result<StudioDocument, StudioRefusal>, over current: StudioDocument, write: StudioWrite) -> StudioDocument? {
        switch result {
        case let .success(next):
            notice = nil
            return put(next, over: current, write: write) ? next : nil
        case let .failure(refusal):
            notice = refusal.message
            return nil
        }
    }

    /// Applies a finished edit or a single action as an undo step of its own, so it never joins a
    /// change made a moment before or after it. A refused or empty edit marks nothing.
    @discardableResult
    func applyAlone(_ result: Result<StudioDocument, StudioRefusal>, over current: StudioDocument, write: StudioWrite) -> StudioDocument? {
        if case let .success(next) = result, next != current { nextIsSeparate = true }
        let applied = apply(result, over: current, write: write)
        if applied == nil { nextIsSeparate = false }
        return applied
    }

    /// Writes a layout that only tidies after a change made outside the studio's history (such as
    /// a source removed from the config), so it is no undo step of its own.
    func tidy(_ layout: HubbarCore.Layout, over current: StudioDocument, write: StudioWrite) {
        var next = current
        next.layout = layout
        guard next != current else { return }
        _ = put(next, over: current, write: write, restoring: true)
    }

    /// Steps back one change. History only moves once the step has been put back.
    func undo(from current: StudioDocument, write: StudioWrite) -> Bool {
        var trial = history
        guard let previous = trial.undo(from: current), put(previous, over: current, write: write, restoring: true) else { return false }
        history = trial
        return true
    }

    /// Steps forward one undone change. History only moves once the step has been put back.
    func redo(from current: StudioDocument, write: StudioWrite) -> Bool {
        var trial = history
        guard let next = trial.redo(from: current), put(next, over: current, write: write, restoring: true) else { return false }
        history = trial
        return true
    }

    /// Writes `next`: the budgets first, since the app may refuse them, then the layout.
    private func put(_ next: StudioDocument, over current: StudioDocument, write: StudioWrite, restoring: Bool = false) -> Bool {
        if next.budgets != current.budgets, let problem = write.budgets(next.budgets) {
            notice = problem
            return false
        }
        if restoring { putting = next }
        // Now, not once the view has drawn it: a second edit in the same moment builds on this one.
        latest = next
        if next.layout != current.layout { write.layout(next.layout) }
        return true
    }
}

/// What a key press asks of the studio: Command Z undoes, Shift Command Z redoes, Command K opens
/// Find or do anything, Command N opens the Add menu, Escape closes what is open and Delete removes
/// what is selected. Command plus and minus zoom, Command 0 shows full size, Command 1 everything
/// and Command 2 the selection.
public enum StudioUndoKey: Equatable, Sendable {
    case undo, redo, close, find, add, delete
    case zoomIn, zoomOut, fullSize, everything, selection

    /// The key as the studio takes it in `window`. A text field being edited keeps its keys, for its
    /// own undo and cancel too, except the one for Find.
    @MainActor public init?(_ event: NSEvent, in window: NSWindow) {
        self.init(event)
        if self != .find, Self.isTyping(in: window) { return nil }
    }

    @MainActor public static func isTyping(in window: NSWindow) -> Bool {
        window.firstResponder is NSText || window.firstResponder is KeyKeeper
    }

    public init?(_ event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        // The keypad and the arrow marks say how a key was made, not what was held with it.
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.keyCode, flags) {
        case (53, []): self = .close
        case (51, []), (117, []): self = .delete
        default:
            switch (event.charactersIgnoringModifiers?.lowercased(), flags) {
            case ("z", .command): self = .undo
            case ("z", [.command, .shift]): self = .redo
            case ("k", .command): self = .find
            case ("n", .command): self = .add
            case ("+", .command), ("=", .command), ("+", [.command, .shift]): self = .zoomIn
            case ("-", .command): self = .zoomOut
            case ("0", .command): self = .fullSize
            case ("1", .command): self = .everything
            case ("2", .command): self = .selection
            default: return nil
            }
        }
    }
}
