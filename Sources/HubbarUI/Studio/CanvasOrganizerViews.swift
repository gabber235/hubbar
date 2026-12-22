import HubbarCore
import SwiftUI

/// An area or note being dragged, in world coordinates. The layout changes once, when the drag
/// ends, so a drag is one undo step and the file is not rewritten on every frame.
struct CanvasOrganizerDrag: Equatable {
    enum Kind: Equatable {
        /// The area's title pill: the area and what lies inside it move.
        case moveArea(String)
        /// The area's corner handle: only its size changes.
        case resizeArea(String)
        case moveNote(String)
    }

    var kind: Kind
    var delta: CanvasPoint
    /// Drawn spots of the nodes a moved area carries that have no saved spot yet, read once when
    /// the drag starts, so the move carries them too.
    var unsavedSpots: [String: CanvasPoint] = [:]

    /// `canvas` as it looks with this drag applied.
    func apply(to canvas: CanvasLayout) -> CanvasLayout {
        switch kind {
        case let .moveArea(id):
            var placed = canvas
            placed.positions.merge(unsavedSpots) { saved, _ in saved }
            return placed.movingArea(id, by: delta)
        case let .resizeArea(id):
            return canvas.resizingArea(id, by: delta)
        case let .moveNote(id):
            return canvas.movingNote(id, by: delta)
        }
    }
}

/// How areas and notes are dragged. The live drag goes into the studio's gesture state, which
/// SwiftUI resets when the drag ends or is cancelled; `ended` saves it.
@MainActor
struct CanvasOrganizerHandlers {
    /// A coordinate space the canvas zoom does not scale.
    let space: String
    let state: GestureState<CanvasOrganizerDrag?>
    /// The world delta for a translation in `space`.
    let worldDelta: (CGSize) -> CanvasPoint
    let unsavedSpots: (CanvasOrganizerDrag.Kind) -> [String: CanvasPoint]
    let ended: (CanvasOrganizerDrag) -> Void

    func gesture(_ kind: CanvasOrganizerDrag.Kind) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(space))
            .updating(state) { value, drag, _ in
                let spots = drag?.unsavedSpots ?? unsavedSpots(kind)
                drag = CanvasOrganizerDrag(kind: kind, delta: worldDelta(value.translation), unsavedSpots: spots)
            }
            .onEnded { value in
                ended(CanvasOrganizerDrag(kind: kind, delta: worldDelta(value.translation), unsavedSpots: unsavedSpots(kind)))
            }
    }
}

// MARK: Area

/// A titled, tinted rectangle behind the nodes. Only the title pill and the corner handle take
/// clicks, so a click on the empty inside reaches the canvas and clears the selection.
struct CanvasAreaView: View {
    let area: CanvasArea
    let selected: Bool
    let handlers: CanvasOrganizerHandlers
    let select: () -> Void
    /// Saves a new title, once, when renaming ends.
    let commitTitle: (String) -> Void
    let retint: (CanvasTint) -> Void
    let remove: () -> Void

    @State private var renaming = false
    /// The title being typed; the layout only hears of it when renaming ends.
    @State private var draft = ""
    @FocusState private var titleFocused: Bool

    var body: some View {
        let tint = Palette.tint(area.tint)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        shape
            .fill(tint.opacity(0.035))
            .overlay(shape.strokeBorder(tint.opacity(selected ? 0.55 : 0.22), lineWidth: selected ? 1.5 : 1))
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
            .onChange(of: selected) { _, isSelected in
                if !isSelected { finishRename() }
            }
            .onDisappear(perform: finishRename)
    }

    private func startRename() {
        select()
        draft = area.title
        renaming = true
    }

    private func finishRename() {
        guard renaming else { return }
        renaming = false
        if draft != area.title { commitTitle(draft) }
    }

    private func titlePill(tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            if renaming {
                TextField("Area name", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .frame(minWidth: 90)
                    .fixedSize()
                    .onSubmit(finishRename)
                    .onAppear { titleFocused = true }
                    .onChange(of: titleFocused) { _, focused in
                        if !focused { finishRename() }
                    }
            } else {
                Text(area.title.isEmpty ? "Untitled area" : area.title)
                    .lineLimit(1)
            }
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? Color.accentColor : tint.opacity(0.35), lineWidth: 1))
        .contentShape(Capsule())
        .onTapGesture(count: 2, perform: startRename)
        .onTapGesture(perform: select)
        .gesture(handlers.gesture(.moveArea(area.id)))
        .contextMenu {
            Button("Rename", action: startRename)
            Menu("Color") {
                ForEach(CanvasTint.allCases, id: \.self) { tint in
                    Button(tint.rawValue.capitalized) { retint(tint) }
                }
            }
            Divider()
            Button("Delete Area", role: .destructive, action: remove)
        }
        .help("Drag to move the area and what is inside it. Double click to rename.")
        .findable("area:\(area.id)")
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
        .gesture(handlers.gesture(.resizeArea(area.id)))
        .help("Drag to resize the area")
    }
}

// MARK: Note

/// A sticky note. A selected note edits in place; otherwise it shows its first line in bold.
struct CanvasNoteView: View {
    static let estimatedHeight: CGFloat = 110

    let note: CanvasNote
    let selected: Bool
    let handlers: CanvasOrganizerHandlers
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
                    .gesture(handlers.gesture(.moveNote(note.id)))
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
        .background(Palette.noteFill, in: shape)
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Palette.noteBorder, lineWidth: selected ? 1.5 : 1))
        .compositingGroup()
        .shadow(color: .black.opacity(0.10), radius: 8, y: 4)
        .contentShape(shape)
        .onTapGesture(perform: select)
        .gesture(handlers.gesture(.moveNote(note.id)), including: editing ? .subviews : .all)
        .onChange(of: selected, initial: true) { _, isSelected in
            if isSelected { startEditing() } else { finishEditing() }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { save() }
        }
        .onDisappear(perform: finishEditing)
        .findable("note:\(note.id)")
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
                    .font(.system(size: 12))
                    .opacity(0.5)
            } else {
                if !note.title.isEmpty {
                    Text(note.title).font(.system(size: 13, weight: .bold))
                }
                if !note.body.isEmpty {
                    Text(note.body).font(.system(size: 12))
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var editor: some View {
        // The hidden copy of the text sizes the note and the editor fills just that, since a text
        // editor would otherwise take all the height it is offered.
        Text(draft + "\n")
            .font(.system(size: 12))
            .padding(.horizontal, 5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
            .hidden()
            .overlay {
                TextEditor(text: $draft)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .focused($focused)
            }
    }
}
