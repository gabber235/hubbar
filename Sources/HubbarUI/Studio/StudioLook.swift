import SwiftUI

// What every box, panel and editor of the studio is made of. Text, space and the colors that carry
// data come from the menus' own scale (Blocks/Theme.swift); this adds only the surfaces under them.

/// The surfaces of the studio, from the canvas at the bottom up to the panel floating over it. Each
/// one stands apart from the one below, so a card is seen before its outline is.
enum Ground {
    /// The canvas everything lies on.
    static let canvas = adaptive(light: 0.932, dark: 0.075, strongLight: 0.90, strongDark: 0.0)
    /// A box on the canvas.
    static let card = adaptive(light: 1, dark: 0.145, strongLight: 1, strongDark: 0.11)
    /// What opens over boxes: an editor, a panel, the dock.
    static let raised = adaptive(light: 0.995, dark: 0.18, strongLight: 1, strongDark: 0.13)
    /// Sunk into a card or panel: a column, a field.
    static let well = adaptive(light: 0.957, dark: 0.098, strongLight: 0.95, strongDark: 0.05)
    /// The line around each of them.
    static let edge = line(light: 0.11, dark: 0.13, strong: 0.65)
    /// The line around something that takes a click or typing.
    static let control = line(light: 0.17, dark: 0.20, strong: 0.8)
    /// Behind an icon, a badge or the row under the pointer.
    static let tint = line(light: 0.06, dark: 0.09, strong: 0.18)

    private static func adaptive(light: Double, dark: Double, strongLight: Double, strongDark: Double) -> Color {
        color { isDark, strong in
            let value = isDark ? (strong ? strongDark : dark) : (strong ? strongLight : light)
            // A trace of blue keeps the greys from looking like paper.
            return NSColor(srgbRed: value, green: min(1, value + 0.004), blue: min(1, value + 0.010), alpha: 1)
        }
    }

    private static func line(light: Double, dark: Double, strong: Double) -> Color {
        color { isDark, isStrong in NSColor(white: isDark ? 1 : 0, alpha: isStrong ? strong : isDark ? dark : light) }
    }

    private static func color(_ pick: @escaping @Sendable (_ isDark: Bool, _ strong: Bool) -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            pick(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, Contrast.isIncreased)
        })
    }
}

/// How round each size of thing is.
enum Corner {
    static let card: CGFloat = 14
    static let group: CGFloat = 10
    static let control: CGFloat = 7

    static func shape(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
}

extension View {
    /// A line around a view that holds controls. It never takes a click: on macOS 26 a line laid
    /// over a view can take every click inside it, not only those on the line.
    func outline(_ line: some View) -> some View { overlay(line.allowsHitTesting(false)) }

    /// A box on the canvas. The shadow belongs to the plain shape behind it, so what is on the card
    /// is never drawn twice; the selected box lifts and carries the accent ring.
    func cardFace(selected: Bool = false) -> some View {
        let shape = Corner.shape(Corner.card)
        return background {
            shape.fill(Ground.card.shadow(.drop(color: .black.opacity(selected ? 0.22 : 0.10), radius: selected ? 16 : 4, y: selected ? 8 : 2)))
        }
        .outline(shape.strokeBorder(selected ? Color.accentColor : Ground.edge, lineWidth: selected ? 2 : 1))
        .background { if selected { shape.stroke(Color.accentColor.opacity(0.22), lineWidth: 8) } }
        .contentShape(shape)
    }

    /// A panel over the canvas: solid, so what is under it never shows through its words.
    func studioPanel(corner: CGFloat = Corner.card) -> some View {
        let shape = Corner.shape(corner)
        return background {
            shape.fill(Ground.raised.shadow(.drop(color: .black.opacity(0.16), radius: 14, y: 5)))
                .overlay(shape.strokeBorder(Ground.edge))
        }
    }

    /// Something sunk into a card that takes blocks: a column, a menu bar, a hover panel.
    func dropWell(hot: Bool, active: Bool) -> some View {
        let shape = Corner.shape(Corner.group)
        return background(hot ? AnyShapeStyle(Color.accentColor.opacity(0.14)) : AnyShapeStyle(Ground.well), in: shape)
            .outline(shape.strokeBorder(hot || active ? Color.accentColor : Ground.edge, lineWidth: hot ? 2 : active ? 1.5 : 1))
    }
}

/// The square at the start of every card, editor and row: an icon, or a budget's short name.
struct Tile: View {
    enum Face: Equatable {
        case symbol(String)
        case letters(String)
    }

    let face: Face
    var size: CGFloat = 28

    var body: some View {
        Group {
            switch face {
            case let .symbol(name): Image(systemName: name).font(.system(size: size * 0.46, weight: .medium))
            case let .letters(text): Text(verbatim: text).font(.system(size: size * (text.count > 2 ? 0.36 : 0.42), weight: .bold))
            }
        }
        .foregroundStyle(Color.primary.opacity(0.85))
        .frame(width: size, height: size)
        .background(Ground.tint, in: Corner.shape(size * 0.27))
        .accessibilityHidden(true)
    }
}

/// Words that may be cut at the end. The tooltip then has them in full; words that fit have none,
/// since it would only repeat them.
struct CutText: View {
    let text: String
    var lines = 1
    @State private var shown = CGSize.zero
    @State private var whole = CGSize.zero

    init(_ text: String, lines: Int = 1) {
        self.text = text
        self.lines = lines
    }

    var body: some View {
        Text(text)
            .lineLimit(lines)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { shown = $0 }
            .background(alignment: .topLeading) {
                // The same words in the same width with nothing holding them back.
                Text(text)
                    .fixedSize(horizontal: lines == 1, vertical: true)
                    .frame(width: lines == 1 ? nil : shown.width, alignment: .leading)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { whole = $0 }
                    .hidden()
                    .accessibilityHidden(true)
            }
            .help(isCut ? text : "")
    }

    private var isCut: Bool { whole.width > shown.width + 1 || whole.height > shown.height + 1 }
}

/// The top of every card: what it is, its name, and one line under it that says the thing to know.
struct CardHeader<Trailing: View>: View {
    let face: Tile.Face
    let name: String
    var caption: Text?
    /// What a press on it does, for VoiceOver: the whole card takes the click.
    var open: () -> Void
    @ViewBuilder let trailing: Trailing

    init(_ face: Tile.Face, _ name: String, caption: Text? = nil, open: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.face = face
        self.name = name
        self.caption = caption
        self.open = open
        self.trailing = trailing()
    }

    var body: some View {
        // From the top, so the tile stays level with the card's dots under a name of two lines.
        HStack(alignment: .top, spacing: 10) {
            Tile(face: face)
            VStack(alignment: .leading, spacing: 1) {
                CutText(name, lines: 2).font(Scale.compact).fixedSize(horizontal: false, vertical: true)
                caption?.font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1)
            }
            .frame(minHeight: 32)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, open)
            Spacer(minLength: 0)
            trailing.frame(minHeight: 32)
        }
    }
}

/// A small word in a capsule: "alert", "Off".
struct StatusWord: View {
    let text: String
    var tone: Reading.Tone = .quiet

    var body: some View {
        Text(text)
            .font(Scale.small.weight(.semibold))
            .foregroundStyle(tone.text)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tone == .quiet || tone == .plain ? AnyShapeStyle(Ground.tint) : AnyShapeStyle(tone.fill.opacity(0.16)), in: Capsule())
            .fixedSize()
    }
}

/// A button of the studio. One size and shape everywhere; what differs is how loud it is.
struct StudioButtonStyle: ButtonStyle {
    enum Kind {
        /// The one thing to do here.
        case primary
        /// Anything else that has a box of its own.
        case plain
        /// Removes something.
        case danger
        /// Only words or an icon, until the pointer is over it.
        case quiet
    }

    var kind: Kind = .plain
    /// As wide as its container.
    var fills = false

    func makeBody(configuration: Configuration) -> some View {
        Face(kind: kind, fills: fills, configuration: configuration)
    }

    private struct Face: View {
        let kind: Kind
        let fills: Bool
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = Corner.shape(Corner.control)
            configuration.label
                .font(Scale.body.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(ink)
                .frame(maxWidth: fills ? .infinity : nil)
                .padding(.horizontal, kind == .quiet ? 8 : 12)
                .padding(.vertical, 6)
                .background(fill, in: shape)
                .overlay { if kind == .plain { shape.strokeBorder(Ground.control) } }
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.4)
                .onHover { hovering = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        }

        private var ink: Color {
            switch kind {
            case .primary: .white
            case .plain, .quiet: .primary
            case .danger: Palette.out
            }
        }

        private var fill: Color {
            let lit = configuration.isPressed ? 2.0 : hovering && enabled ? 1 : 0
            return switch kind {
            case .primary: Color.accentColor.mix(with: .black, by: lit * 0.08)
            case .plain: Color.primary.opacity(0.03 + lit * 0.05)
            case .danger: Palette.out.opacity(0.10 + lit * 0.07)
            case .quiet: Color.primary.opacity(lit * 0.07)
            }
        }
    }
}

extension PrimitiveButtonStyle where Self == ReachableButtonStyle<StudioButtonStyle> {
    static func studio(_ kind: StudioButtonStyle.Kind = .plain, fills: Bool = false) -> Self {
        ReachableButtonStyle(look: StudioButtonStyle(kind: kind, fills: fills))
    }
}

/// A small button that is only an icon. Its help is also what VoiceOver says; the tooltip adds the
/// keys that do the same.
struct IconButton: View {
    let symbol: String
    let help: String
    let shortcut: Shortcut?
    var size: CGFloat = 22
    let action: () -> Void

    init(_ symbol: String, _ help: String, _ shortcut: Shortcut? = nil, size: CGFloat = 22, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.shortcut = shortcut
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(ReachableButtonStyle(look: IconButtonStyle(size: size), corner: size * 0.27))
            .help(shortcut.map { "\(help)  \($0.mark)" } ?? help)
            .accessibilityLabel(help)
    }
}

private struct IconButtonStyle: ButtonStyle {
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View { Face(size: size, configuration: configuration) }

    private struct Face: View {
        let size: CGFloat
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(hovering && enabled ? Color.primary : Palette.caption)
                .frame(width: size, height: size)
                .background(Color.primary.opacity(!enabled ? 0 : configuration.isPressed ? 0.16 : hovering ? 0.09 : 0), in: Corner.shape(size * 0.27))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.3)
                .onHover { hovering = $0 }
        }
    }
}

/// A few choices side by side, the chosen one raised.
struct Segments<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let choices: [(value: Value, title: String)]
    /// As wide as its container.
    var fills = true

    init(_ label: String, selection: Binding<Value>, fills: Bool = true, _ choices: [(value: Value, title: String)]) {
        self.label = label
        _selection = selection
        self.fills = fills
        self.choices = choices
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.value) { choice in
                let chosen = choice.value == selection
                Button { selection = choice.value } label: {
                    Text(choice.title)
                        .font(Scale.body.weight(chosen ? .semibold : .regular))
                        .foregroundStyle(chosen ? Color.primary : Palette.caption)
                        .lineLimit(1)
                        .frame(maxWidth: fills ? .infinity : nil)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background { if chosen { Corner.shape(5).fill(Ground.raised.shadow(.drop(color: .black.opacity(0.18), radius: 1.5, y: 0.5))) } }
                        .overlay { if chosen { Corner.shape(5).strokeBorder(Ground.edge) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bare)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Ground.tint, in: Corner.shape(Corner.control))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

// MARK: Fields

/// A setting with its name over it, and a few words under it only where the name is not enough.
struct Setting<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(Scale.small.weight(.medium)).foregroundStyle(Palette.caption)
            content
            if let note { Note(note) }
        }
    }
}

/// Small words that explain.
struct Note: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(Scale.small).foregroundStyle(Palette.caption).fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// The box a text field, or a menu that picks one of many, sits in.
    func fieldFace() -> some View { modifier(FieldFace()) }

    /// The same box for a view that knows itself whether it has the keyboard. All of it lies behind
    /// the field, so a click meets nothing but the field.
    func fieldFace(focused: Bool) -> some View {
        let shape = Corner.shape(Corner.control)
        return textFieldStyle(.plain)
            .font(Scale.body)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background {
                shape.fill(Ground.well)
                    .overlay(shape.strokeBorder(focused ? Color.accentColor : Ground.control, lineWidth: focused ? 2 : 1))
            }
    }
}

private struct FieldFace: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content.focused($focused).fieldFace(focused: focused)
    }
}

/// A named text field. A secret one hides what is typed.
struct Field: View {
    let title: String
    @Binding var text: String
    let prompt: String
    var secret = false
    /// What its number counts, after it.
    var unit: String?
    var note: String?

    init(_ title: String, _ text: Binding<String>, prompt: String = "", secret: Bool = false, unit: String? = nil, note: String? = nil) {
        self.title = title
        _text = text
        self.prompt = prompt
        self.secret = secret
        self.unit = unit
        self.note = note
    }

    var body: some View {
        Setting(title, note: note) {
            HStack(spacing: 6) {
                if secret {
                    SecureField(title, text: $text, prompt: Text(prompt))
                } else {
                    TextField(title, text: $text, prompt: Text(prompt))
                }
                if let unit { Text(unit).foregroundStyle(Palette.caption) }
            }
            .labelsHidden()
            .fieldFace()
        }
    }
}

/// An editor: what it edits at the top, its settings, and at the end the button that removes it.
/// It scrolls when the window is too low for it.
struct EditorPane<Trailing: View, Content: View, Footer: View>: View {
    let face: Tile.Face
    let title: String
    let kind: String?
    /// The words of the remove button and what it does, unless it has to stay.
    var remove: (title: String, action: () -> Void)?
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content
    /// Stays in view under the settings while they scroll.
    @ViewBuilder let footer: Footer

    init(
        _ face: Tile.Face, _ title: String, kind: String? = nil, remove: (title: String, action: () -> Void)? = nil,
        @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing = { EmptyView() },
        @ViewBuilder footer: () -> Footer = { EmptyView() }
    ) {
        self.face = face
        self.title = title
        self.kind = kind
        self.remove = remove
        self.content = content()
        self.trailing = trailing()
        self.footer = footer()
    }

    var body: some View {
        VStack(spacing: 0) {
            settings
            if Footer.self != EmptyView.self {
                Divider()
                VStack(alignment: .leading, spacing: 10) { footer }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
            }
        }
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Tile(face: face)
                    VStack(alignment: .leading, spacing: 1) {
                        CutText(title, lines: 2).font(Scale.compact).accessibilityAddTraits(.isHeader)
                        if let kind { Text(kind).font(Scale.small).foregroundStyle(Palette.caption) }
                    }
                    Spacer(minLength: 0)
                    trailing
                }
                content
                if let remove {
                    Button(action: remove.action) { Label(remove.title, systemImage: "trash") }
                        .buttonStyle(.studio(.danger, fills: true))
                        .padding(.top, 4)
                }
            }
            .padding(16)
        }
        .scrollIndicators(.never)
    }
}

/// One of many, picked from a menu, in the same box as a text field.
struct Choices<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let choices: [(value: Value, title: String)]

    init(_ label: String, selection: Binding<Value>, _ choices: [(value: Value, title: String)]) {
        self.label = label
        _selection = selection
        self.choices = choices
    }

    var body: some View {
        Menu {
            Picker(label, selection: $selection) {
                ForEach(choices, id: \.value) { Text($0.title).tag($0.value) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack {
                Text(choices.first { $0.value == selection }?.title ?? "").lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.caption)
            }
            .fieldFace()
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        // The arrows go through the choices, since a menu only opens under a pointer.
        .reachable(turn: turn)
        .accessibilityLabel(label)
        .accessibilityValue(choices.first { $0.value == selection }?.title ?? "")
    }

    private func turn(_ step: Int) {
        guard let now = choices.firstIndex(where: { $0.value == selection }), choices.indices.contains(now + step) else { return }
        selection = choices[now + step].value
    }
}

/// A yes or no: the words on the left, the switch at the far right.
struct SwitchRow: View {
    let title: String
    let id: String?
    @Binding var isOn: Bool

    init(_ title: String, id: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.id = id
        _isOn = isOn
    }

    var body: some View {
        HStack {
            Text(title).font(Scale.body)
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityIdentifier(id ?? "")
                .reachable(corner: 9, press: { isOn.toggle() })
        }
    }
}

/// How wide a menu or panel is, between two words rather than as a number of points.
struct WidthSlider: View {
    @Binding var width: Double
    let range: ClosedRange<Double>

    var body: some View {
        HStack(spacing: 8) {
            Text("Narrow")
            // No step of its own: a stepped slider draws a mark for each.
            Slider(value: Binding(get: { width }, set: { width = ($0 / 20).rounded() * 20 }), in: range)
                .controlSize(.small)
                .accessibilityLabel("Width")
                .reachable(turn: { width = min(max(width + Double($0) * 20, range.lowerBound), range.upperBound) })
            Text("Wide")
        }
        .font(Scale.small)
        .foregroundStyle(Palette.caption)
    }
}

/// Draws a view larger and takes the room that needs, which a plain scale effect does not.
struct Scaled<Content: View>: View {
    let factor: CGFloat
    let content: Content

    init(by factor: CGFloat, @ViewBuilder content: () -> Content) {
        self.factor = factor
        self.content = content()
    }

    var body: some View {
        Room(factor: factor) { content.scaleEffect(factor, anchor: .topLeading) }
    }

    private struct Room: SwiftUI.Layout {
        let factor: CGFloat

        func sizeThatFits(proposal _: ProposedViewSize, subviews: LayoutSubviews, cache _: inout ()) -> CGSize {
            let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
            return CGSize(width: size.width * factor, height: size.height * factor)
        }

        func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: LayoutSubviews, cache _: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: .unspecified)
        }
    }
}

extension View {
    /// Keeps an editor readable on a canvas zoomed out: never smaller on screen than nine tenths of
    /// its size. It follows the zoom the canvas came to rest at, so a zoom under way draws nothing.
    func readable(at zoom: CGFloat) -> some View { Scaled(by: readableScale(at: zoom)) { self } }
}

func readableScale(at zoom: CGFloat) -> CGFloat { max(1, 0.9 / zoom) }
