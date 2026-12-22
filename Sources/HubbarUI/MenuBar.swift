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
        HStack(spacing: 0) {
            ForEach(Array(Self.parts(blocks, content).enumerated()), id: \.element.block.id) { index, part in
                MenuBarItem(block: part.block, content: content, tags: part.tags)
                    // What is about someone else stands a little further away.
                    .padding(.leading, index == 0 ? 0 : part.continues ? 10 : 14)
            }
        }
        .font(MenuBarItem.font)
        .monospacedDigit()
        .fixedSize()
        .frame(height: 18)
    }

    /// One block of the strip, with what tells it from the blocks around it.
    struct Part {
        let block: Block
        /// The short names to draw, by entity: where the strip is about several of a kind, and the
        /// block before it is not about the same one.
        let tags: [String: String]
        /// Whether it goes on about whom the block before it was about.
        let continues: Bool
    }

    @MainActor
    static func parts(_ blocks: [Block], _ content: MenuContent) -> [Part] {
        let shown = blocks.filter { BlockView.shows($0, content, on: .menuBar) }.map { ($0, content.entities($0.subject)) }
        var known: [Block.Topic: [any BlockEntity]] = [:]
        for entity in shown.flatMap(\.1) {
            let topic = type(of: entity).topic
            if known[topic, default: []].contains(where: { $0.key == entity.key }) == false { known[topic, default: []].append(entity) }
        }
        var before: String?
        return shown.map { block, entities in
            let ids = entities.map { "\(type(of: $0).topic) \($0.key)" }
            defer { before = ids.last }
            var tags: [String: String] = [:]
            if !block.uses(on: .menuBar).contains(where: { $0.info?.place == .name }) {
                for (entity, id) in zip(entities, ids) where id != before {
                    let all = known[type(of: entity).topic] ?? []
                    if all.count > 1 { tags[entity.key] = all.shortNames[entity.key] }
                }
            }
            return Part(block: block, tags: tags, continues: ids.first == before)
        }
    }

    @MainActor
    public static func shows(_ content: MenuContent) -> Bool {
        shows(blocks: content.layout.menuBar, content: content)
    }

    @MainActor
    public static func shows(blocks: [Block], content: MenuContent) -> Bool {
        blocks.contains { BlockView.shows($0, content, on: .menuBar) }
    }

    /// The whole strip in words, for VoiceOver.
    @MainActor
    public static func summary(_ content: MenuContent) -> String {
        summary(blocks: content.layout.menuBar, content: content)
    }

    @MainActor
    public static func summary(blocks: [Block], content: MenuContent) -> String {
        parts(blocks, content).flatMap { part in
            content.entities(part.block.subject).flatMap { entity in
                part.block.uses(on: .menuBar).flatMap { $0.readings(of: entity, content) }.map { reading in
                    let whose = part.tags[entity.key] != nil && !reading.title.contains(entity.name) ? "\(entity.name) " : ""
                    return "\(whose)\(reading.title) \(reading.value)\(reading.unit.map { " \($0)" } ?? reading.barUnit ?? "")"
                }
            }
        }
        .joined(separator: ", ")
    }
}

/// One block in the menu bar, as it is set: for each metric a small shape, its number, and the
/// number's word, each when asked. The tone colors the number. A block about each of several
/// repeats for every one, with its short name before it.
struct MenuBarItem: View {
    static let font = Font.system(size: 13, weight: .medium)

    let block: Block
    let content: MenuContent
    /// The short name before each entity that needs one; by itself a block names each of several.
    var tags: [String: String]?

    var body: some View {
        let entities = content.entities(block.subject)
        let uses = block.uses(on: .menuBar)
        let tags = tags ?? MenuBarStrip.parts([block], content).first?.tags ?? [:]
        HStack(spacing: entities.count > 1 ? 14 : 10) {
            ForEach(entities, id: \.key) { entity in
                HStack(spacing: 6) {
                    if let name = tags[entity.key] { tag(name) }
                    ForEach(uses) { use in
                        let readings = use.readings(of: entity, content)
                        ForEach(Array(readings.enumerated()), id: \.offset) { _, reading in
                            piece(use, reading, tagged: readings.count > 1 || reading.named)
                        }
                    }
                }
            }
        }
    }

    private func piece(_ use: MetricUse, _ reading: Reading, tagged: Bool) -> some View {
        HStack(spacing: tagged ? 3 : 4) {
            if tagged, let window = reading.window { tag(window.shortLabel) }
            if let figure = use.figure(reading) {
                FigureView(figure: figure, size: .menuBar)
            }
            if use.info?.place == .name || use.isOn(.number) {
                Text(verbatim: reading.value + use.suffix(reading))
                    .foregroundStyle(reading.tone == .plain ? Color.primary : reading.tone.text)
            }
        }
        .help(reading.help)
    }

    private func tag(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.caption)
    }
}
