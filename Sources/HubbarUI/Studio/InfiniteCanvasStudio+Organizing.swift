import HubbarCore
import SwiftUI

/// Areas, notes and saved views on the studio canvas: the layers that draw them and the edits
/// they make to the layout.
extension InfiniteCanvasStudio {
    func areasLayer(_ areas: [CanvasArea]) -> some View {
        ForEach(areas) { area in
            CanvasAreaView(
                area: area,
                selected: selection == .area(area.id),
                handlers: organizerHandlers,
                select: { select(.area(area.id)) },
                commitTitle: { title in editCanvas { $0.setTitle(title, ofArea: area.id) } },
                retint: { tint in editCanvas { $0.setTint(tint, ofArea: area.id) } },
                remove: {
                    editCanvas { $0.removeArea(area.id) }
                    if selection == .area(area.id) { selection = nil }
                }
            )
            .offset(x: area.x, y: area.y)
        }
    }

    func notesLayer(_ notes: [CanvasNote]) -> some View {
        ForEach(notes) { note in
            CanvasNoteView(
                note: note,
                selected: selection == .note(note.id),
                handlers: organizerHandlers,
                select: { select(.note(note.id)) },
                commit: { text in editCanvas { $0.setText(text, ofNote: note.id) } }
            )
            .offset(x: note.x, y: note.y)
        }
    }

    /// Applies a finished edit or a single action to the canvas as an undo step of its own, so it
    /// never joins a change made a moment before or after it.
    func editCanvas(_ change: (inout CanvasLayout) -> Void) {
        var canvas = layout.canvas
        change(&canvas)
        guard canvas != layout.canvas else { return }
        editor.separateNextChange()
        layout.canvas = canvas
    }

    private func select(_ next: StudioSelection) {
        editor.notice = nil
        selection = next
    }

    private var organizerHandlers: CanvasOrganizerHandlers {
        CanvasOrganizerHandlers(
            space: Self.viewportSpace,
            state: $organizerDrag,
            worldDelta: { viewport.worldDelta(forScreenDelta: $0) },
            unsavedSpots: unsavedSpots(carriedBy:),
            ended: { drag in layout.canvas = drag.apply(to: layout.canvas) }
        )
    }

    /// Spots of the nodes a moved area carries that were never placed, read once when it starts.
    private func unsavedSpots(carriedBy kind: CanvasOrganizerDrag.Kind) -> [String: CanvasPoint] {
        guard case let .moveArea(id) = kind else { return [:] }
        let unsaved = nodeIDs(in: layout, preview: content).filter { layout.canvas.positions[$0] == nil }
        let drawn = Dictionary(uniqueKeysWithValues: unsaved.map { ($0, position(for: $0, in: layout, preview: content)) })
        return layout.canvas.unsavedSpots(carriedBy: id, drawn: drawn)
    }

    /// The world point at the middle of what the canvas shows, where new areas and notes go.
    var visibleCenter: CanvasPoint {
        viewport.worldPoint(for: CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2))
    }

    func viewsStrip(shownLayout: HubbarCore.Layout, preview: MenuContent) -> some View {
        let bounds = currentContentBounds(in: shownLayout, preview: preview)
        let everything = bounds.width > 1 ? CanvasViewport.fit(bounds: bounds, in: viewportSize) : CanvasViewport()
        return CanvasViewsStrip(
            views: shownLayout.canvas.views,
            current: viewport.camera,
            everything: everything.camera,
            open: { camera in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) {
                    viewport = CanvasViewport(camera: camera)
                }
            },
            save: { editCanvas { $0.saveView(viewport.camera) } },
            rename: { id, name in editCanvas { $0.renameView(id, to: name) } },
            remove: { id in editCanvas { $0.removeView(id) } }
        )
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
    }
}
