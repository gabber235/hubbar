import AppKit
import HubbarCore
import SwiftUI

/// The menu bar item. A menu bar label shows only text and images, so the layout's menu bar
/// blocks are drawn as one small picture, in the menu bar's own light or dark, keeping their
/// shapes and colors. A gauge stands in while there is nothing to show.
public struct MenuBarLabel: View {
    let content: MenuContent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    public init(content: MenuContent) {
        self.content = content
    }

    public var body: some View {
        if MenuBarStrip.shows(content), let image = picture() {
            Image(nsImage: image)
                .accessibilityLabel(MenuBarStrip.summary(content))
        } else {
            Image(systemName: "gauge.with.dots.needle.33percent")
        }
    }

    private func picture() -> NSImage? {
        let renderer = ImageRenderer(content: MenuBarStrip(content: content)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, content.locale))
        renderer.scale = displayScale
        let image = renderer.nsImage
        image?.isTemplate = false
        return image
    }
}

/// The menu bar blocks in a row, as they appear in the menu bar.
public struct MenuBarStrip: View {
    let content: MenuContent

    public init(content: MenuContent) {
        self.content = content
    }

    public var body: some View {
        HStack(spacing: 10) {
            ForEach(content.layout.menuBar) { block in
                MenuBarItem(block: block, content: content)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .monospacedDigit()
        .fixedSize()
        .frame(height: 18)
    }

    @MainActor
    static func shows(_ content: MenuContent) -> Bool {
        content.layout.menuBar.contains { MenuBarItem.shows($0, content) }
    }

    /// The whole strip in words, for VoiceOver.
    @MainActor
    static func summary(_ content: MenuContent) -> String {
        content.layout.menuBar.compactMap { block in
            BlockView.reading(block, content).map { "\($0.title) \($0.value)\($0.unit.map { " \($0)" } ?? "")" }
        }.joined(separator: ", ")
    }
}

/// One block in the menu bar, as it is set: a small shape, its number, and the number's word,
/// each when asked. The tone colors the number.
struct MenuBarItem: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        if let pool = content.pool(block.subject) {
            switch block.kind {
            case .name:
                Text(block.choice(.name, on: .menuBar) == "short" ? pool.short : pool.name)
            case .gauge:
                if let figure = BlockView.figure(block, content, on: .menuBar) {
                    FigureView(figure: figure, small: true)
                }
            default:
                if let reading = BlockView.reading(block, content, on: .menuBar) {
                    HStack(spacing: 4) {
                        if let figure = BlockView.figure(block, content, on: .menuBar) {
                            FigureView(figure: figure, small: true)
                        }
                        if block.isOn(.number, on: .menuBar) {
                            Text(verbatim: reading.value + suffix(reading))
                                .foregroundStyle(reading.tone == .plain ? Color.primary : reading.tone.text)
                        }
                    }
                    .help(reading.help)
                }
            }
        }
    }

    private func suffix(_ reading: Reading) -> String {
        block.isOn(.word, on: .menuBar) ? reading.unit.map { " \($0)" } ?? "" : reading.barUnit ?? ""
    }

    @MainActor
    static func shows(_ block: Block, _ content: MenuContent) -> Bool {
        guard content.pool(block.subject) != nil else { return false }
        return [.name, .gauge].contains(block.kind) || BlockView.reading(block, content) != nil
    }
}
