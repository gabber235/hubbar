import HubbarCore
import SwiftUI

/// The saved views as a segmented strip: "Everything", each saved view by name, and a button that
/// saves the current camera. The segment whose camera the canvas shows right now is highlighted.
struct CanvasViewsStrip: View {
    let views: [CanvasView]
    /// Read where it rests, so a moving canvas does not draw this again.
    let camera: StudioCamera
    /// The camera that fits all content, which "Everything" goes to.
    let everything: CanvasCamera
    let open: (CanvasCamera) -> Void
    let save: () -> Void
    let rename: (String, String) -> Void
    let remove: (String) -> Void

    @State private var renaming: String?
    @State private var draft = ""
    @FocusState private var draftFocused: Bool

    var body: some View {
        HStack(spacing: 2) {
            segment("Everything", spot: everything)
            ForEach(views) { view in
                if renaming == view.id {
                    TextField("View name", text: $draft)
                        .textFieldStyle(.plain)
                        .focused($draftFocused)
                        .frame(width: 96)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .onSubmit { finishRename(view.id) }
                        .onAppear { draftFocused = true }
                        .onChange(of: draftFocused) { _, focused in
                            if !focused { finishRename(view.id) }
                        }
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
            Button(action: save) {
                Label("Save view", systemImage: "plus")
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Save where the canvas looks now as a view")
        }
        .font(.callout.weight(.medium))
    }

    private func segment(_ name: String, spot: CanvasCamera) -> some View {
        let active = Self.same(spot, camera.resting.camera)
        return Button { open(spot) } label: {
            Text(name)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(active ? Color.primary.opacity(0.12) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? .primary : .secondary)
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
