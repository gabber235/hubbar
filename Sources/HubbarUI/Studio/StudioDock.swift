import HubbarCore
import SwiftUI

/// What floats over the canvas along its bottom edge, and the block that follows the pointer.
extension InfiniteCanvasStudio {
    var dock: some View {
        HStack(spacing: 8) {
            Button { undoStep() } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.plain)
            .disabled(!editor.history.canUndo)
            .help("Undo (Command Z)")

            Button { redoStep() } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .buttonStyle(.plain)
            .disabled(!editor.history.canRedo)
            .help("Redo (Shift Command Z)")

            Divider().frame(height: 16)

            Button { toggleAddMenu() } label: {
                // The whole label takes the click, the gap between icon and word too.
                Label("Add", systemImage: "plus").contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(addMenuPlace != nil ? Color.accentColor : Color.primary)
            .help("Add a source, budget, menu, hover panel, block, area or note (Command N)")

            Button { toggleCommands() } label: {
                Label("Find", systemImage: "magnifyingglass").contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(commandsOpen ? Color.accentColor : Color.primary)
            .help("Find a box or do anything (Command K)")

            Divider().frame(height: 16)

            Button { arrange() } label: {
                Label("Arrange", systemImage: "sparkles.rectangle.stack")
            }
            .buttonStyle(.plain)
            .help("Arrange and center all connected nodes")

            Divider().frame(height: 16)

            HStack(spacing: 4) {
                Button { camera.zoom(by: 1 / Self.zoomStep) } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.plain)
                .help("Zoom out (Command minus)")

                ZoomLabel(camera: camera)
                    .onTapGesture { showEverything() }
                    .help("Fit canvas to view (Command 1)")

                Button { camera.zoom(by: Self.zoomStep) } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.plain)
                .help("Zoom in (Command plus)")
            }
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
    }

    /// How much one press zooms: every press looks like the same step, near or far.
    static let zoomStep: CGFloat = 1.2

    /// Where a dragged block can be dropped to remove it.
    func removeZoneView(hot: Bool) -> some View {
        Label("Drop here to remove the block", systemImage: "trash")
            .font(.callout.weight(.medium))
            .foregroundStyle(hot ? Color.white : Palette.out)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(hot ? Palette.out : Color(nsColor: .windowBackgroundColor), in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.out.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: hot ? [] : [5, 4])))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(StudioSpace.root)) } action: { frame in
                measures.removeZone = frame.offsetBy(dx: 0, dy: -Self.liveBarHeight)
            }
            .transition(.opacity)
    }

    func viewsStrip(_ scene: StudioScene) -> some View {
        CanvasViewsStrip(
            views: scene.layout.canvas.views,
            camera: camera,
            everything: CanvasViewport.fit(bounds: scene.bounds, in: camera.size).camera,
            open: { camera.fly(to: CanvasViewport(camera: $0)) },
            save: saveView,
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

/// The zoom in percent. It reads the camera itself, so zooming draws only this again.
private struct ZoomLabel: View {
    let camera: StudioCamera

    var body: some View {
        Text("\(camera.percent)%")
            .font(.caption.monospacedDigit())
            .frame(width: 38)
    }
}

/// The dragged block under the pointer, as large as it is on the canvas.
struct LiftedBlockOverlay: View {
    let drag: StudioBlockDrag
    let content: MenuContent
    let drags: StudioDrags

    var body: some View {
        let scale = drag.isNew ? 1 : drags.camera.restingZoom
        LiftedStudioBlock(drag: drag, content: content)
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: drags.pointer.x - drag.grabOffset.x * scale, y: drags.pointer.y - drag.grabOffset.y * scale)
            .allowsHitTesting(false)
    }
}

private struct LiftedStudioBlock: View {
    let drag: StudioBlockDrag
    let content: MenuContent

    var body: some View {
        let surface: Surface = drag.dropTarget?.target.surface ?? {
            switch drag.source {
            case let .existing(_, origin): origin.surface
            case .palette: .menu
            }
        }()
        let block = drag.shown(on: surface)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Group {
            if surface == .menuBar {
                BlockFace(block: block, surface: surface, content: content)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            } else {
                BlockFace(block: block, surface: surface, content: content)
                    .padding(8)
                    .frame(width: max(140, drag.size.width), alignment: .leading)
            }
        }
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.24), radius: 18, y: 10)
        .scaleEffect(1.03)
        .opacity(drag.dropTarget == nil && !drag.isNew ? 0.72 : 1)
    }
}
