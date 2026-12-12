import HubbarCore
import SwiftUI

/// The blocks a person can add, as a panel the toolbar's Add block button opens over the canvas.
/// Drag a block onto a column, a menu bar or a hover panel, or click one to add it where the last
/// edit was.
struct StudioBlockPalette: View {
    @Binding var layout: HubbarCore.Layout
    @Binding var selection: StudioSelection?
    let activeTarget: SurfaceTarget?
    let dragCallbacks: StudioDragCallbacks
    let draggingPaletteKind: Block.Kind?
    let rootSpace: String
    let close: () -> Void

    var body: some View {
        let target = insertTarget
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Add a block").font(.headline)
                    Text("Drag one onto a column, menu bar or hover panel. A click adds it to \(targetLabel(target)).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close (Escape)")
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(target.surface.studioKinds, id: \.self) { kind in
                        tile(kind, into: target)
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollDisabled(draggingPaletteKind != nil)
        }
        .padding(14)
        .frame(width: 560)
        .frame(maxHeight: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
    }

    private func tile(_ kind: Block.Kind, into target: SurfaceTarget) -> some View {
        let info = BlockInfo.of(kind)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: info.symbol).foregroundStyle(Palette.used)
                Text(info.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            Text(info.summary)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(9)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
        .opacity(draggingPaletteKind == kind ? 0.45 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture {
            if let id = layout.insert(kind, into: target, at: layout[target].count) {
                selection = .block(id)
            }
        }
        .studioBlockDrag(.palette(kind: kind), space: rootSpace, callbacks: dragCallbacks)
        .help(info.summary)
    }

    /// Where a click adds a block: the surface last edited, else the first item's first column.
    private var insertTarget: SurfaceTarget {
        if let activeTarget, layout.targetExists(activeTarget) { return activeTarget }
        if let item = layout.items.first, let column = item.columns.first {
            return .column(itemID: item.id, columnID: column.id)
        }
        return .menuBar(itemID: layout.items.first?.id ?? "main")
    }

    private func targetLabel(_ target: SurfaceTarget) -> String {
        switch target {
        case let .menuBar(itemID):
            "the menu bar of \(layout.items.first { $0.id == itemID }?.name ?? itemID)"
        case let .column(itemID, columnID):
            "\(layout.items.first { $0.id == itemID }?.columns.first { $0.id == columnID }?.title ?? "a column") in \(layout.items.first { $0.id == itemID }?.name ?? itemID)"
        case let .hover(panelID):
            "the hover panel \(layout.hoverPanels.first { $0.id == panelID }?.name ?? panelID)"
        }
    }
}
