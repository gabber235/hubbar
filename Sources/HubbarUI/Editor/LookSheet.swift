import HubbarCore
import SwiftUI

/// Every look one kind offers on a surface, each drawn as the block would draw it and named, so a
/// single still shows them all side by side. The menu sheet draws each look at regular and wide
/// widths, since several looks change with the room they get.
public struct LookSheet: View {
    let kind: Block.Kind
    let surface: Surface
    let content: MenuContent

    public init(kind: Block.Kind, on surface: Surface, content: MenuContent) {
        self.kind = kind
        self.surface = surface
        self.content = content
    }

    /// The kinds that offer more than one look on `surface`, the ones a sheet is worth drawing for.
    public static func kinds(on surface: Surface) -> [Block.Kind] {
        surface.kinds.filter { looks($0, on: surface).count > 1 }
    }

    static func looks(_ kind: Block.Kind, on surface: Surface) -> [BlockSetting.Choice] {
        BlockSettings.of(kind, on: surface).first { $0.key == .look }?.choices ?? []
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Self.looks(kind, on: surface), id: \.self) { look in
                VStack(alignment: .leading, spacing: 6) {
                    Text(look.label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if surface == .menuBar {
                        MenuBarLabel(content: shown([block(look, width: .regular)]))
                    } else {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(widths, id: \.self) { width in
                                let block = block(look, width: width)
                                BlockView(block: block, content: content)
                                    .frame(width: Hero.width(block), alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
    }

    /// A list of every pool or account always takes a whole row, so it needs one width only.
    private var widths: [Block.Width] {
        BlockView.takesRow(kind) ? [.wide] : [.regular, .wide]
    }

    private func block(_ look: BlockSetting.Choice, width: Block.Width) -> Block {
        Block(id: "\(kind.rawValue)-\(look.value)-\(width.rawValue)", kind: kind, width: width, options: [BlockSetting.Key.look.rawValue: look.value])
    }

    private func shown(_ menuBar: [Block]) -> MenuContent {
        var content = content
        content.layout.menuBar = menuBar
        return content
    }
}
