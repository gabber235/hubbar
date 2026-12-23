import AppKit
import HubbarCore
import Observation

/// Where the studio's edits land: the budgets go to the app (which may refuse them), the layout to
/// the view's binding.
struct StudioWrite {
    /// Saves the budgets; returns why it could not, or nil when it did.
    var budgets: ([Config.Budget]) -> String?
    var layout: (HubbarCore.Layout) -> Void
    /// Saves the sources, with the secrets of those that come back; returns the secrets of those that
    /// went, or why it could not.
    var sources: ([SourceConfig], RemovedSecrets) -> Result<RemovedSecrets, StudioRefusal> = { _, _ in .failure(StudioRefusal("Sources can't be changed here.")) }
}

/// One short line over the canvas about what was just done, and what takes it back.
struct StudioWord: Equatable {
    enum Offer: Equatable { case undo, redo }

    let words: String
    var offer: Offer?
}

/// The studio's edits outside the view: wire edits, undo and redo, and the notice that says why an
/// edit did not happen. One object, so an action closure from an earlier render (a key monitor, a
/// drag) still reaches the same history the toolbar reads.
@MainActor @Observable
final class StudioEditor {
    private(set) var history = StudioHistory()
    /// Why the last edit could not happen, shown until the next canvas action.
    var notice: String? {
        didSet {
            if notice != nil { word = nil }
            nextPage = nil
        }
    }
    /// What to add first when that is what the notice asks for.
    private(set) var nextPage: StudioAddMenu.Page?
    /// What just happened, shown for a few seconds or until something else happens.
    private(set) var word: StudioWord?
    @ObservationIgnored private var wordTask: Task<Void, Never>?
    /// The document as of the latest change, for closures from an earlier render whose own inputs
    /// are stale.
    private(set) var latest: StudioDocument?
    /// The document undo or redo is putting back, so that change is not recorded as a new step.
    private var putting: StudioDocument?
    /// Whether the next change is a step of its own (`separateNextChange`).
    private var nextIsSeparate = false
    private var nextWords: String?
    /// Secrets of the sources the next change took away, until its step holds them.
    @ObservationIgnored private var removed = RemovedSecrets()

    init(history: StudioHistory = StudioHistory()) {
        self.history = history
    }

    /// What the studio edits right now, given the document the view shows.
    func document(shown: StudioDocument) -> StudioDocument {
        latest ?? shown
    }

    /// Makes the next change its own undo step, for a finished edit or a single action. Call it
    /// only right before a write that changes the document, so it never lingers onto a later change.
    ///
    /// `saying` tells what it did in a line over the canvas, for a change too large to follow.
    func separateNextChange(saying words: String? = nil) {
        nextIsSeparate = true
        nextWords = words
    }

    /// Takes `separateNextChange` back, when no change came of it.
    func changeTogether() {
        nextIsSeparate = false
        nextWords = nil
    }

    /// Records a change the view saw, unless undo or redo made it.
    func changed(from old: StudioDocument, to new: StudioDocument, at now: Date = Date()) {
        latest = new
        let separate = nextIsSeparate, words = nextWords, removed = removed
        changeTogether()
        self.removed = RemovedSecrets()
        if new == putting {
            putting = nil
            return
        }
        history.record(old, at: now, separate: separate, removed: removed)
        // Someone who removed something by mistake may not have seen what.
        let change = StudioChange(from: old, to: new)
        if words != nil || change.kind == .removed { say(words ?? change.words, offer: .undo) } else { word = nil }
    }

    /// Shows one short line for a few seconds.
    func say(_ words: String, offer: StudioWord.Offer? = nil) {
        word = StudioWord(words: words, offer: offer)
        wordTask?.cancel()
        wordTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { self?.word = nil }
        }
    }

    /// Says why an edit can't happen before something else is added, and offers to add it.
    func refuse(_ why: String, untilAdding page: StudioAddMenu.Page) {
        notice = why
        nextPage = page
    }

    func hush() { word = nil }

    /// Says what a step back or forward changed, such as "Undone: Removed Claude".
    private func tell(_ verb: String, _ old: StudioDocument, _ new: StudioDocument, offer: StudioWord.Offer) {
        say("\(verb): \(StudioChange(from: old, to: new).words)", offer: offer)
    }

    /// Applies a wire edit and returns the edited document, or notes why it did not happen.
    @discardableResult
    func apply(_ result: Result<StudioDocument, StudioRefusal>, over current: StudioDocument, write: StudioWrite) -> StudioDocument? {
        switch result {
        case let .success(next):
            notice = nil
            guard let went = put(next, over: current, write: write) else { return nil }
            removed.add(went)
            return next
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
        if applied == nil { changeTogether() }
        return applied
    }

    /// Steps back one change. History only moves once the step has been put back.
    func undo(from current: StudioDocument, write: StudioWrite) -> Bool {
        var trial = history
        guard let previous = trial.undo(from: current, put: { put($0, over: current, write: write, restoring: $1) }) else { return false }
        history = trial
        tell("Undone", previous, current, offer: .redo)
        return true
    }

    /// Steps forward one undone change. History only moves once the step has been put back.
    func redo(from current: StudioDocument, write: StudioWrite) -> Bool {
        var trial = history
        guard let next = trial.redo(from: current, put: { put($0, over: current, write: write, restoring: $1) }) else { return false }
        history = trial
        tell("Redone", current, next, offer: .undo)
        return true
    }

    /// Writes `next`: the budgets and sources first, since the app may refuse them, then the layout.
    /// Undo and redo are `restoring` the secrets of what comes back. Returns the secrets of the
    /// sources that went, or nil when it was refused.
    private func put(_ next: StudioDocument, over current: StudioDocument, write: StudioWrite, restoring: RemovedSecrets? = nil) -> RemovedSecrets? {
        var went = RemovedSecrets()
        if next.budgets != current.budgets, let problem = write.budgets(next.budgets) {
            notice = problem
            return nil
        }
        if next.sources != current.sources {
            switch write.sources(next.sources, restoring ?? RemovedSecrets()) {
            case let .success(secrets): went = secrets
            case let .failure(refusal):
                let stuck = next.budgets == current.budgets ? nil : write.budgets(current.budgets)
                notice = refusal.message + (stuck.map { " The budgets changed all the same, and could not be put back: \($0)" } ?? "")
                return nil
            }
        }
        if restoring != nil { putting = next }
        // Now, not once the view has drawn it: a second edit in the same moment builds on this one.
        latest = next
        if next.layout != current.layout { write.layout(next.layout) }
        return went
    }
}
