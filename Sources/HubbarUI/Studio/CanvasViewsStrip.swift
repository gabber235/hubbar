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

    @State private var renaming: String?
    @State private var draft = ""

    var body: some View {
        if folded {
            Menu {
                Button("Everything") { open(everything) }
                ForEach(views) { view in Button(view.name) { open(view.camera) } }
                Divider()
                Button("Save view", action: save)
            } label: { Label("Views", systemImage: "eye") }
                .menuStyle(.button)
                .buttonStyle(.studio(.quiet))
                .fixedSize()
        } else {
            HStack(spacing: 0) {
                segment("Everything", spot: everything)
                ForEach(views) { view in
                    if renaming == view.id {
                        KeyboardField(prompt: "View name", text: $draft, font: .systemFont(ofSize: 13, weight: .medium)) { _ in finishRename(view.id) }
                            .frame(width: 96)
                            .fieldFace()
                    } else {
                        segment(view.name, spot: view.camera)
                            .contextMenu {
                                Button("Rename") {
                                    draft = view.name
                                    renaming = view.id
                                }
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

    private func finishRename(_ id: String) {
        guard renaming == id else { return }
        rename(id, draft)
        renaming = nil
    }

    /// Whether two cameras look at the same place, within a fraction of a point.
    static func same(_ lhs: CanvasCamera, _ rhs: CanvasCamera) -> Bool {
        abs(lhs.x - rhs.x) < 0.5 && abs(lhs.y - rhs.y) < 0.5 && abs(lhs.zoom - rhs.zoom) < 0.001
    }
}
