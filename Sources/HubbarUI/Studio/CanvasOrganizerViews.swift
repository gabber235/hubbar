import HubbarCore
import SwiftUI

/// A box, area or note being dragged, in world coordinates. The layout changes once, when the drag
/// ends, so a drag is one undo step and the file is not rewritten on every frame.
struct CanvasOrganizerDrag: Equatable {
    enum Kind: Equatable {
        case moveNode(StudioNode)
        /// The area's title pill: the area and what lies inside it move.
        case moveArea(String)
        /// The area's corner handle: only its size changes.
        case resizeArea(String)
        case moveNote(String)
        /// Everything that is picked.
        case moveGroup(CanvasGroup)

        /// The one thing this moves.
        var moved: StudioSelection? {
            switch self {
            case let .moveNode(node): StudioSelection(node)
            case let .moveArea(id): .area(id)
            case let .moveNote(id): .note(id)
            case .resizeArea, .moveGroup: nil
            }
        }
    }

    var kind: Kind
    var delta: CanvasPoint
    /// Drawn spots of the nodes this moves that have no saved spot yet, read once when the drag
    /// starts, so the move carries them too.
    var unsavedSpots: [String: CanvasPoint] = [:]

    /// `canvas` as it looks with this drag applied.
    func apply(to canvas: CanvasLayout) -> CanvasLayout {
        var placed = canvas
        placed.positions.merge(unsavedSpots) { saved, _ in saved }
        switch kind {
        case let .moveNode(node):
            if let spot = placed[node] { placed[node] = CanvasPoint(x: spot.x + delta.x, y: spot.y + delta.y) }
            return placed
        case let .moveArea(id): return placed.movingArea(id, by: delta)
        case let .resizeArea(id): return canvas.resizingArea(id, by: delta)
        case let .moveNote(id): return canvas.movingNote(id, by: delta)
        case let .moveGroup(group): return placed.moving(group, by: delta)
        }
    }
}

// MARK: Area

/// A titled, tinted rectangle behind the nodes. Only the title pill and the corner handle take
/// clicks, so a click on the empty inside reaches the canvas and clears the selection.
struct CanvasAreaView: View {
    let area: CanvasArea
    let selected: Bool
    /// Whether its name is being typed.
    let open: Bool
    /// Drags one part of it.
    let drag: (CanvasOrganizerDrag.Kind) -> CanvasDragHandler
    let select: () -> Void
    /// Starts renaming, and ends it.
    let rename: () -> Void
    let close: () -> Void
    /// Saves a new title, once, when renaming ends.
    let commitTitle: (String) -> Void

    @State private var renaming = false
    /// The title being typed; the layout only hears of it when renaming ends.
    @State private var draft = ""

    var body: some View {
        let tint = Palette.tint(area.tint)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        shape
            .fill(tint.opacity(0.07))
            .overlay(shape.strokeBorder(selected ? Color.accentColor : tint.opacity(Contrast.isIncreased ? 0.9 : 0.4), lineWidth: selected ? 2 : 1))
            .allowsHitTesting(false)
            .frame(width: area.width, height: area.height)
            .overlay(alignment: .topLeading) {
                titlePill(tint: tint)
                    .alignmentGuide(.top) { $0[VerticalAlignment.center] }
                    .padding(.leading, 16)
            }
            .overlay(alignment: .bottomTrailing) {
                resizeHandle(tint: tint)
            }
            .onChange(of: open, initial: true) { _, isOpen in
                if isOpen { startRename() } else { finishRename() }
            }
            .onDisappear(perform: finishRename)
    }

    private func startRename() {
        guard !renaming else { return }
        draft = area.title
        renaming = true
    }

    private func finishRename() {
        guard renaming else { return }
        renaming = false
        if draft != area.title { commitTitle(draft) }
        close()
    }

    private func titlePill(tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            if renaming {
                KeyboardField(prompt: "Area name", text: $draft, font: .systemFont(ofSize: 13, weight: .semibold)) { _ in finishRename() }
                    .frame(minWidth: 90)
                    .fixedSize()
            } else {
                CutText(area.title.isEmpty ? "Untitled area" : area.title)
            }
        }
        .font(Scale.body.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Ground.card, in: Capsule())
        .outline(Capsule().strokeBorder(selected ? Color.accentColor : tint.opacity(0.6), lineWidth: selected ? 2 : 1))
        .contentShape(Capsule())
        .onTapGesture(count: 2, perform: rename)
        .onTapGesture(perform: select)
        .canvasDrag(minimum: 3, drag(.moveArea(area.id)))
        .help("Drag to move it with what is inside. Double click to rename.", .rename)
        .accessibilityAddTraits(.isButton)
        .findable("area:\(area.id)")
        .picked(selected)
    }

    private func resizeHandle(tint: Color) -> some View {
        Canvas { context, size in
            var grip = Path()
            for inset in [4.0, 8.0] {
                grip.move(to: CGPoint(x: size.width - 4, y: inset + 4))
                grip.addLine(to: CGPoint(x: inset + 4, y: size.height - 4))
            }
            context.stroke(grip, with: .color(tint.opacity(selected ? 0.8 : 0.45)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        .frame(width: 20, height: 20)
        .contentShape(Rectangle())
        .pointerStyle(.frameResize(position: .bottomTrailing))
        .canvasDrag(minimum: 3, drag(.resizeArea(area.id)))
        .help("Drag to resize the area")
    }
}

// MARK: Note

/// A sticky note. An open note edits in place; otherwise it shows its first line in bold.
struct CanvasNoteView: View {
    nonisolated static let estimatedHeight: CGFloat = 110

    let note: CanvasNote
    let selected: Bool
    /// Whether its text is being typed.
    let open: Bool
    /// Drags one part of it.
    let drag: (CanvasOrganizerDrag.Kind) -> CanvasDragHandler
    let select: () -> Void
    /// Saves the note's text, once, when editing ends or the editor loses focus, so typing is one
    /// undo step and one save rather than one per key.
    let commit: (String) -> Void

    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 12, bottomTrailingRadius: 12, topTrailingRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if editing {
                // A grip above the text, so a note being edited can still be dragged.
                Capsule()
                    .fill(Palette.noteText.opacity(0.25))
                    .frame(width: 28, height: 4)
                    .frame(maxWidth: .infinity, minHeight: 14)
                    .contentShape(Rectangle())
                    .canvasDrag(minimum: 3, drag(.moveNote(note.id)))
                    .findable("note-grip")
                editor
            } else {
                reading
                    .padding(.top, 14)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(width: note.width, alignment: .topLeading)
        .frame(minHeight: 72, alignment: .topLeading)
        .foregroundStyle(Palette.noteText)
        .background { shape.fill(Palette.noteFill.shadow(.drop(color: .black.opacity(selected ? 0.2 : 0.1), radius: selected ? 12 : 4, y: selected ? 6 : 2))) }
        .outline(shape.strokeBorder(selected ? Color.accentColor : Palette.noteBorder, lineWidth: selected ? 2 : 1))
        .contentShape(shape)
        .onTapGesture(perform: select)
        .canvasDrag(minimum: 3, drag(.moveNote(note.id)), including: editing ? .subviews : .all)
        .onChange(of: open, initial: true) { _, isOpen in
            if isOpen { startEditing() } else { finishEditing() }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { save() }
        }
        .onDisappear(perform: finishEditing)
        .findable("note:\(note.id)")
        .picked(selected)
    }

    private func startEditing() {
        guard !editing else { return }
        draft = note.text
        editing = true
        focused = true
    }

    private func finishEditing() {
        guard editing else { return }
        save()
        editing = false
    }

    private func save() {
        if editing, draft != note.text { commit(draft) }
    }

    private var reading: some View {
        VStack(alignment: .leading, spacing: 4) {
            if note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Empty note")
                    .font(Scale.body)
                    .opacity(0.5)
            } else {
                if !note.title.isEmpty {
                    Text(note.title).font(Scale.body.weight(.semibold))
                }
                if !note.body.isEmpty {
                    Text(note.body).font(Scale.body)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var editor: some View {
        // The hidden copy of the text sizes the note and the editor fills just that, since a text
        // editor would otherwise take all the height it is offered.
        Text(draft + "\n")
            .font(Scale.body)
            .padding(.horizontal, 5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
            .hidden()
            .overlay {
                TextEditor(text: $draft)
                    .font(Scale.body)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .focused($focused)
            }
    }
}
