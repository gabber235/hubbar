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

    static let minimumAreaSize = CGSize(width: 160, height: 100)

    var kind: Kind
    var delta: CanvasPoint

    /// `canvas` as it looks with this drag applied. Moving an area reads saved node positions, so
    /// the caller passes a canvas with every drawn node's spot saved.
    func apply(to canvas: CanvasLayout) -> CanvasLayout {
        var next = canvas
        switch kind {
        case let .moveArea(id):
            return canvas.movingArea(id, by: delta)
        case let .resizeArea(id):
            guard let index = next.areas.firstIndex(where: { $0.id == id }) else { return canvas }
            next.areas[index].width = max(Self.minimumAreaSize.width, next.areas[index].width + delta.x)
            next.areas[index].height = max(Self.minimumAreaSize.height, next.areas[index].height + delta.y)
        case let .moveNote(id):
            guard let index = next.notes.firstIndex(where: { $0.id == id }) else { return canvas }
            next.notes[index].x += delta.x
            next.notes[index].y += delta.y
        }
        return next
    }
}

/// What an area or note calls while it is dragged. Translations are in `space`, which is not
/// scaled by the canvas zoom, so the studio converts them to world deltas itself.
@MainActor
struct CanvasOrganizerHandlers {
    let space: String
    let changed: (CanvasOrganizerDrag.Kind, DragGesture.Value) -> Void
    let ended: (CanvasOrganizerDrag.Kind, DragGesture.Value) -> Void

    func gesture(_ kind: CanvasOrganizerDrag.Kind) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(space))
            .onChanged { changed(kind, $0) }
            .onEnded { ended(kind, $0) }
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
    @Binding var title: String
    let retint: (CanvasTint) -> Void
    let remove: () -> Void

    @State private var renaming = false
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
    }

    private func titlePill(tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            if renaming {
                TextField("Area name", text: $title)
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .frame(minWidth: 90)
                    .fixedSize()
                    .onSubmit { renaming = false }
                    .onAppear { titleFocused = true }
                    .onChange(of: titleFocused) { _, focused in
                        if !focused { renaming = false }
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
        .onTapGesture(count: 2) {
            select()
            renaming = true
        }
        .onTapGesture(perform: select)
        .gesture(handlers.gesture(.moveArea(area.id)))
        .contextMenu {
            Button("Rename") {
                select()
                renaming = true
            }
            Menu("Color") {
                ForEach(CanvasTint.allCases, id: \.self) { tint in
                    Button(tint.rawValue.capitalized) { retint(tint) }
                }
            }
            Divider()
            Button("Delete Area", role: .destructive, action: remove)
        }
        .help("Drag to move the area and what is inside it. Double click to rename.")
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
    @Binding var text: String

    @FocusState private var focused: Bool

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 12, bottomTrailingRadius: 12, topTrailingRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if selected {
                // A grip above the text, so a note being edited can still be dragged.
                Capsule()
                    .fill(Palette.noteText.opacity(0.25))
                    .frame(width: 28, height: 4)
                    .frame(maxWidth: .infinity, minHeight: 14)
                    .contentShape(Rectangle())
                    .gesture(handlers.gesture(.moveNote(note.id)))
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
        .shadow(color: .black.opacity(0.10), radius: 8, y: 4)
        .contentShape(shape)
        .onTapGesture(perform: select)
        .gesture(handlers.gesture(.moveNote(note.id)), including: selected ? .subviews : .all)
        .onChange(of: selected, initial: true) { _, isSelected in focused = isSelected }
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
        Text(text + "\n")
            .font(.system(size: 12))
            .padding(.horizontal, 5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
            .hidden()
            .overlay {
                TextEditor(text: $text)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .focused($focused)
            }
    }
}
