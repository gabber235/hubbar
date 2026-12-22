import HubbarCore
import SwiftUI

/// Every look one metric offers on a surface, each drawn as a block would draw it and named, so a
/// single still shows them all side by side. The menu sheet draws each look at regular and wide
/// widths, since several looks change with the room they get.
public struct LookSheet: View {
    let block: Block
    let surface: Surface
    let content: MenuContent

    public init(block: Block, on surface: Surface, content: MenuContent) {
        self.block = block
        self.surface = surface
        self.content = content
    }

    /// A block for every metric, for stills of all of them.
    public static var blocks: [Block] {
        MetricInfo.all.map { Block(id: "\($0.topic.rawValue)-\($0.metric.rawValue)", $0.metric, about: .follow($0.topic)) }
    }

    /// Whether there is more than one look on `surface`, so a sheet is worth drawing.
    public static func hasLooks(_ block: Block, on surface: Surface) -> Bool {
        looks(block, on: surface).count > 2
    }

    private static func looks(_ block: Block, on surface: Surface) -> [BlockSetting.Choice] {
        block.uses(on: surface).first?.info?.looks(on: surface) ?? []
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Self.looks(block, on: surface), id: \.self) { look in
                VStack(alignment: .leading, spacing: 6) {
                    Text(look.label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if surface == .menuBar {
                        MenuBarStrip(blocks: [block(look, .regular)], content: content)
                    } else {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach([Block.Width.regular, .wide], id: \.self) { width in
                                BlockView(block: block(look, width), content: content)
                                    .frame(width: Hero.width(block(look, width)), alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
    }

    private func block(_ look: BlockSetting.Choice, _ width: Block.Width) -> Block {
        var block = block
        block.width = width
        block.shows[0].options[BlockSetting.Key.look.rawValue] = look.value
        return block
    }
}
