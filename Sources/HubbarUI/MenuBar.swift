import AppKit
import HubbarCore
import SwiftUI

/// The menu bar item. A menu bar label shows only text and images, so the entry's menu bar
/// blocks are drawn as one small picture, in the menu bar's own light or dark, keeping their
/// shapes and colors. A gauge stands in while there is nothing to show.
public struct MenuBarLabel: View {
    let blocks: [Block]
    let content: MenuContent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    public init(content: MenuContent) {
        self.blocks = content.layout.menuBar
        self.content = content
    }

    public init(entry: MenuBarEntry, content: MenuContent) {
        self.blocks = entry.menuBar
        self.content = content
    }

    public var body: some View {
        if MenuBarStrip.shows(blocks: blocks, content: content), let image = Self.renderImage(blocks: blocks, content: content, colorScheme: colorScheme, scale: displayScale) {
            Image(nsImage: image)
                .accessibilityLabel(MenuBarStrip.summary(blocks: blocks, content: content))
        } else {
            Image(systemName: "gauge.with.dots.needle.33percent")
        }
    }

    /// Renders a menu bar strip to an `NSImage`, shared between `MenuBarLabel` and AppKit `NSStatusItem`s.
    @MainActor
    public static func renderImage(blocks: [Block], content: MenuContent, colorScheme: ColorScheme, scale: CGFloat) -> NSImage? {
        guard MenuBarStrip.shows(blocks: blocks, content: content) else { return nil }
        let renderer = ImageRenderer(content: MenuBarStrip(blocks: blocks, content: content)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, content.locale))
        renderer.scale = scale
        let image = renderer.nsImage
        image?.isTemplate = false
        return image
    }
}

/// The menu bar blocks in a row, as they appear in the menu bar.
public struct MenuBarStrip: View {
    let blocks: [Block]
    let content: MenuContent

    public init(content: MenuContent) {
        self.blocks = content.layout.menuBar
        self.content = content
    }

    public init(blocks: [Block], content: MenuContent) {
        self.blocks = blocks
        self.content = content
    }

    public var body: some View {
        HStack(spacing: 10) {
            ForEach(blocks) { block in
                MenuBarItem(block: block, content: content)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .monospacedDigit()
        .fixedSize()
        .frame(height: 18)
    }

    @MainActor
    public static func shows(_ content: MenuContent) -> Bool {
        shows(blocks: content.layout.menuBar, content: content)
    }

    @MainActor
    public static func shows(blocks: [Block], content: MenuContent) -> Bool {
        blocks.contains { MenuBarItem.shows($0, content) }
    }

    /// The whole strip in words, for VoiceOver.
    @MainActor
    public static func summary(_ content: MenuContent) -> String {
        summary(blocks: content.layout.menuBar, content: content)
    }

    @MainActor
    public static func summary(blocks: [Block], content: MenuContent) -> String {
        blocks.compactMap { block in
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
        switch block.kind {
        case .machineCPU, .machineMemory, .machineDisk, .machineNetwork, .creditBalance:
            if let reading = BlockView.reading(block, content, on: .menuBar) {
                HStack(spacing: 4) {
                    Image(systemName: symbol(for: block.kind))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(reading.tone == .plain ? Color.secondary : reading.tone.text)
                    Text(verbatim: reading.value + (reading.barUnit ?? ""))
                        .foregroundStyle(reading.tone == .plain ? Color.primary : reading.tone.text)
                }
                .help(reading.help)
            }
        default:
            if let pool = content.pool(block.subject) {
                switch block.kind {
                case .name:
                    Text(block.choice(.name, on: .menuBar) == "short" ? pool.short : pool.name)
                case .gauge:
                    if let figure = BlockView.figure(block, content, on: .menuBar) {
                        FigureView(figure: figure, small: true)
                    }
                case .used where block.windowSelection(on: .menuBar) == .all:
                    let windows = content.windows(for: pool, selection: .all)
                    let down = block.countsDown(on: .menuBar)
                    let look = block.look(on: .menuBar)
                    if windows.count > 1 {
                        HStack(spacing: 6) {
                            ForEach(windows) { win in
                                let reading = UsedBlock.reading(for: win, pool: pool, content: content, down: down)
                                HStack(spacing: 3) {
                                    Text(win.length.shortLabel)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    if let fig = UsedBlock.figure(for: win, look: look, down: down, now: content.now) {
                                        FigureView(figure: fig, small: true)
                                    }
                                    if block.isOn(.number, on: .menuBar) {
                                        Text(verbatim: reading.value + suffix(reading))
                                            .foregroundStyle(reading.tone == .plain ? Color.primary : reading.tone.text)
                                    }
                                }
                            }
                        }
                    } else if let reading = BlockView.reading(block, content, on: .menuBar) {
                        singleReadingView(reading)
                    }
                case .reset where block.windowSelection(on: .menuBar) == .all:
                    let windows = content.windows(for: pool, selection: .all).filter { $0.resetsAt != nil }
                    let down = block.countsDown(on: .menuBar)
                    let look = block.look(on: .menuBar)
                    if windows.count > 1 {
                        HStack(spacing: 6) {
                            ForEach(windows) { win in
                                if let reset = win.resetsAt {
                                    let reading = ResetBlock.reading(for: win, reset: reset, content: content, down: down)
                                    HStack(spacing: 3) {
                                        Text(win.length.shortLabel)
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                        if let fig = ResetBlock.figure(for: win, look: look, down: down, now: content.now) {
                                            FigureView(figure: fig, small: true)
                                        }
                                        if block.isOn(.number, on: .menuBar) {
                                            Text(verbatim: reading.value)
                                                .foregroundStyle(reading.tone == .plain ? Color.primary : reading.tone.text)
                                        }
                                    }
                                }
                            }
                        }
                    } else if let reading = BlockView.reading(block, content, on: .menuBar) {
                        singleReadingView(reading)
                    }
                default:
                    if let reading = BlockView.reading(block, content, on: .menuBar) {
                        singleReadingView(reading)
                    }
                }
            }
        }
    }

    private func singleReadingView(_ reading: Reading) -> some View {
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

    private func symbol(for kind: Block.Kind) -> String {
        switch kind {
        case .machineCPU: "cpu"
        case .machineMemory: "memorychip"
        case .machineDisk: "internaldrive"
        case .machineNetwork: "network"
        case .creditBalance: "creditcard"
        default: "circle"
        }
    }

    private func suffix(_ reading: Reading) -> String {
        block.isOn(.word, on: .menuBar) ? reading.unit.map { " \($0)" } ?? "" : reading.barUnit ?? ""
    }

    @MainActor
    static func shows(_ block: Block, _ content: MenuContent) -> Bool {
        if [.machineCPU, .machineMemory, .machineDisk, .machineNetwork, .creditBalance].contains(block.kind) {
            return BlockView.reading(block, content, on: .menuBar) != nil
        }
        guard content.pool(block.subject) != nil else { return false }
        return [.name, .gauge].contains(block.kind) || BlockView.reading(block, content) != nil
    }
}
