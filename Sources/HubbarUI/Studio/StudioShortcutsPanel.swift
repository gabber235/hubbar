import SwiftUI

/// Every shortcut on one page, in groups, straight from the table that runs them.
struct StudioShortcutsPanel: View {
    let close: () -> Void
    @Environment(\.shortcutsFromAnywhere) private var anywhere

    private static let columns: [[String]] = [["Go around", "Pick several", "Make"], ["Change", "In a menu"], ["Look"]]

    var body: some View {
        ZStack {
            // A press beside it closes it, as with any panel.
            Color.black.opacity(0.25).contentShape(Rectangle()).onTapGesture(perform: close).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Shortcuts").font(Scale.compact).accessibilityAddTraits(.isHeader)
                    Spacer()
                    IconButton("xmark", "Close", .close, size: 26, action: close)
                }
                ScrollView {
                    HStack(alignment: .top, spacing: 36) {
                        ForEach(Self.columns, id: \.self) { titles in
                            VStack(alignment: .leading, spacing: 22) {
                                ForEach(Shortcut.groups.filter { titles.contains($0.title) }) { group in
                                    section(group.title) {
                                        ForEach(group.lines) { line in row(line.words, line.marks) }
                                    }
                                }
                                if titles == Self.columns.last {
                                    section("With the mouse") {
                                        ForEach(Shortcut.gestures, id: \.words) { gesture in row(gesture.words, [gesture.how]) }
                                    }
                                    if let anywhere { section("From anywhere") { anywhere } }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(24)
            .frame(maxWidth: 980, maxHeight: 660)
            .fixedSize(horizontal: false, vertical: true)
            .findable("shortcuts")
            .studioPanel()
            .padding(24)
        }
        .environment(\.keyboardReach, true)
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(Scale.compact).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
            rows()
        }
    }

    private func row(_ words: String, _ marks: [String]) -> some View {
        HStack(spacing: 4) {
            Text(words).font(Scale.body)
            Spacer(minLength: 10)
            ForEach(Self.together(marks), id: \.self) { KeyCap($0) }
        }
        .accessibilityElement(children: .combine)
    }

    /// Four arrows with the same keys held are one cap: "⌥ ↑↓←→".
    private static func together(_ marks: [String]) -> [String] {
        guard marks.count > 1, let first = marks.first else { return marks }
        let held = first.dropLast()
        guard marks.allSatisfy({ $0.dropLast() == held }) else { return marks }
        let keys = marks.compactMap(\.last).map(String.init).joined(separator: " ")
        return [held.isEmpty ? keys : "\(held) \(keys)"]
    }
}

/// A key as it is drawn everywhere.
struct KeyCap: View {
    let mark: String

    init(_ mark: String) { self.mark = mark }

    var body: some View {
        Text(mark)
            .font(Scale.small.weight(.medium))
            .foregroundStyle(Palette.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(minWidth: 22)
            .background(Ground.tint, in: Corner.shape(5))
            .lineLimit(1)
            .fixedSize()
    }
}

extension EnvironmentValues {
    /// The shortcuts that work in any app, which only the app itself can set up.
    @Entry public var shortcutsFromAnywhere: AnyView?
}
