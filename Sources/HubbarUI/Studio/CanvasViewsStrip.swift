import HubbarCore
import SwiftUI

/// Places on the canvas to go to: everything, each saved view by name, and a button that saves where
/// it looks now. The one the canvas shows right now is lit.
struct CanvasViewsStrip: View {
    let views: [CanvasView]
    let camera: StudioCamera
    /// The camera that fits all content, which "Everything" goes to.
    let everything: CanvasCamera
    /// Whether they fold into one menu.
    var folded = false
    let open: (CanvasCamera) -> Void
    let save: () -> Void
    let rename: (String, String) -> Void
    let remove: (String) -> Void

    @Binding var renaming: String?

    var body: some View {
        if folded {
            // The menu holds no field, so the name being changed stands beside it.
            if let view = views.first(where: { $0.id == renaming }) { nameField(view) }
            Menu {
                Button("Everything") { open(everything) }
                ForEach(views) { view in Button(view.name) { open(view.camera) } }
                Divider()
                Button("Save view", action: save)
            } label: { Label("Views", systemImage: "eye") }
                .menuStyle(.button)
                // A menu ignores `.studio()`, which is a style that presses by itself.
                .buttonStyle(StudioButtonStyle(kind: .quiet))
                .fixedSize()
        } else {
            HStack(spacing: 0) {
                segment("Everything", spot: everything)
                ForEach(views) { view in
                    if renaming == view.id {
                        nameField(view)
                    } else {
                        segment(view.name, spot: view.camera)
                            .contextMenu {
                                Button("Rename") { renaming = view.id }
                                Button("Delete", role: .destructive) { remove(view.id) }
                            }
                    }
                }
                Button(action: save) { Label("Save view", systemImage: "bookmark").foregroundStyle(Palette.caption) }
                    .buttonStyle(.studio(.quiet))
                    .help("Keep where the canvas looks now as a view")
            }
        }
    }

    private func segment(_ name: String, spot: CanvasCamera) -> some View {
        Segment(name: name, spot: spot, camera: camera) { open(spot) }
    }

    /// One place to go. It reads where the camera rests itself, so the rest of the dock does not.
    private struct Segment: View {
        let name: String
        let spot: CanvasCamera
        let camera: StudioCamera
        let open: () -> Void

        var body: some View {
            let active = CanvasViewsStrip.same(spot, camera.resting.camera)
            Button(action: open) { Text(name).foregroundStyle(active ? Color.primary : Palette.caption) }
                .buttonStyle(.studio(.quiet))
                .background { if active { Corner.shape(Corner.control).fill(Ground.tint) } }
                .accessibilityAddTraits(active ? .isSelected : [])
        }
    }

    private func nameField(_ view: CanvasView) -> some View {
        NameField(draft: view.name) { name in
            guard renaming == view.id else { return }
            renaming = nil
            if let name { rename(view.id, name) }
        }
        .id(view.id)
    }

    /// The name of a view while it is typed. It starts as the name it has, whoever asked for it.
    private struct NameField: View {
        @State var draft: String
        /// Gets the new name, or nil when Escape leaves it as it was.
        let done: (String?) -> Void

        var body: some View {
            KeyboardField(prompt: "View name", text: $draft, font: .systemFont(ofSize: 13, weight: .medium)) { ending in
                done(ending == .cancelled ? nil : draft)
            }
            .frame(width: 96)
            .fieldFace()
        }
    }

    /// Whether two cameras look at the same place, within a fraction of a point.
    static func same(_ lhs: CanvasCamera, _ rhs: CanvasCamera) -> Bool {
        abs(lhs.x - rhs.x) < 0.5 && abs(lhs.y - rhs.y) < 0.5 && abs(lhs.zoom - rhs.zoom) < 0.001
    }
}
