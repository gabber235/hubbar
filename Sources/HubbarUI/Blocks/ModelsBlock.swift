import HubbarCore
import SwiftUI

/// Which models this window's use went to, each as a share of the list price total. Compact shows
/// the top two, regular four, wide every model.
struct ModelsBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let shares = Self.shares(block, content), !shares.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(shares.prefix(Self.count(block.width)), id: \.model) { share in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(share.model)
                            Spacer()
                            Text(share.part.percent).foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .monospacedDigit()
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.secondary.opacity(0.15))
                                Capsule().fill(Color.accentColor).frame(width: geometry.size.width * share.part / 100)
                            }
                        }
                        .frame(height: 4)
                    }
                }
            }
        }
    }

    static func text(_ block: Block, _ content: MenuContent) -> Text? {
        guard let shares = shares(block, content), !shares.isEmpty else { return nil }
        let top = shares.prefix(block.width == .compact ? 1 : block.width == .regular ? 2 : 3)
        return Text(verbatim: top.map { "\($0.model) \($0.part.percent)" }.joined(separator: ", "))
    }

    private static func count(_ width: Block.Width) -> Int {
        switch width {
        case .compact: 2
        case .regular: 4
        case .wide: .max
        }
    }

    /// Each model's share of the window's spend, in percent, most first.
    private static func shares(_ block: Block, _ content: MenuContent) -> [(model: String, part: Double)]? {
        guard let pool = content.pool(block.subject), let stats = content.stats[pool.id], stats.spent > 0 else { return nil }
        return stats.models.map { ($0.model, $0.dollars / stats.spent * 100) }
    }
}
