/// What a surface shows, as plain data. A renderer turns it into native views; it can be compared,
/// stored and drawn again later.
public indirect enum View: Hashable, Sendable {
    case label(String, style: Style, tone: Tone)
    /// An SF Symbol.
    case icon(String, tone: Tone)
    /// A shape of its own, and what it says to who can't see it.
    case drawing(Drawing, says: String, tone: Tone)
    /// A share from 0 to 100, as a bar or a ring. `mark` is a tick to compare it with, and `then`
    /// is how far it is expected to come, drawn softer.
    case meter(Shape, percent: Double, tone: Tone, mark: Double? = nil, then: Double? = nil)
    case chart([Double], tone: Tone)
    /// A column for each, with an average or other level to compare them with.
    case bars([Part], tone: Tone, level: Double? = nil, done: Double? = nil)
    /// One bar made of all of them, each with its share.
    case parts([Part])
    /// When something was so, or how much there was of it then.
    case timeline([Block], tone: Tone)
    case button(Button)
    /// All of the view is the button.
    case pressable(View, Button)
    /// Without a gap in points it has hubbar's usual one.
    case stack(Axis, [View], gap: Double? = nil, align: Align? = nil)
    /// Fills the room it is given. At the back of `over` that is the room of what lies on it.
    case shape(Form, tone: Tone)
    case padded(View, Double)
    case card([View], active: Bool)
    /// So many beside each other, and the rest in rows under them.
    case grid([View], across: Int)
    /// On top of each other, the first at the back.
    case over([View])
    case sized(View, width: Double?, height: Double?)
    /// The first that fits in the room there is, or in `within` points; otherwise the last.
    case fits([View], within: Double?)
    /// `detail` opens beside it while the pointer rests on it.
    case hover(View, detail: View)
    case divider
    /// Takes the room that is left in a row, so what follows sits at the far side.
    case spacer
    /// Hidden on purpose, which is not the same as having nothing to show.
    case hidden(String)
    /// A part that could not be worked out. It shows as a problem in its own place, so one bad
    /// machine does not blank a whole menu.
    case trouble(String)

    public enum Tone: Hashable, Sendable {
        case normal, quiet, accent, warning, critical
        /// A color of the program's own, as 0xRRGGBB.
        case color(UInt32)

        static let named: KeyValuePairs = ["normal": Tone.normal, "quiet": .quiet, "accent": .accent, "warning": .warning, "critical": .critical]

        init?(_ name: String) {
            if let known = Self.named.first(where: { $0.key == name }) { self = known.value; return }
            guard name.hasPrefix("#"), name.count == 7, name.dropFirst().allSatisfy(\.isHexDigit), let color = UInt32(name.dropFirst(), radix: 16) else { return nil }
            self = .color(color)
        }

        var name: String {
            guard case let .color(color) = self else { return Self.named.first { $0.value == self }?.key ?? "" }
            let digits = String(color, radix: 16)
            return "#" + String(repeating: "0", count: 6 - digits.count) + digits
        }
    }
    public enum Style: String, CaseIterable, Sendable { case body, small, strong, number, title }
    public enum Shape: String, Sendable { case bar, ring }
    /// `columns` are beside each other and equally wide.
    public enum Axis: String, CaseIterable, Sendable { case row, column, columns }
    /// Where views of different sizes meet, across the way they are laid out.
    public enum Align: String, CaseIterable, Sendable { case start, center, end }
    public enum Form: String, CaseIterable, Sendable { case circle, capsule, plate, rectangle }

    /// One of several amounts.
    public struct Part: Hashable, Sendable {
        public let name: String
        public let value: Double
    }

    /// From where to where on a line from 0 to 1, and how high of 1.
    public struct Block: Hashable, Sendable {
        public let start: Double
        public let end: Double
        public let height: Double
    }

    /// Something to press. What it does is up to the program, in the moment the press arrives.
    public struct Button: Hashable, Sendable, Codable {
        public let title: String
        public let press: String
        /// Which of several this one is about, such as a machine's name.
        public let about: String?
        /// What pressing it asks of the world. The runtime only reports it.
        public let asks: Request?
    }

    /// Every button that can be pressed on this view.
    public var buttons: [Button] {
        if case let .button(button) = self { return [button] }
        // A button on another would leave it open which of them is pressed.
        if case let .pressable(_, button) = self { return [button] }
        // What opens beside the pointer is only to read: it goes when the pointer leaves for it.
        if case let .hover(view, _) = self { return view.buttons }
        return inside.flatMap(\.buttons)
    }

    /// What opens beside parts of it, in order.
    public var details: [View] {
        if case let .hover(view, detail) = self { return view.details + [detail] }
        return inside.flatMap(\.details)
    }

    /// The views this one is made of.
    public var inside: [View] {
        switch self {
        case let .stack(_, parts, _, _), let .card(parts, _), let .grid(parts, _), let .over(parts), let .fits(parts, _): parts
        case let .sized(view, _, _), let .padded(view, _), let .pressable(view, _): [view]
        case let .hover(view, detail): [view, detail]
        case .label, .icon, .drawing, .meter, .chart, .bars, .parts, .timeline, .button, .shape, .divider, .spacer, .hidden, .trouble: []
        }
    }

    /// What it says, for a tooltip and for VoiceOver.
    public var spoken: String {
        switch self {
        case let .label(text, _, _): text
        case let .drawing(_, says, _): says
        case let .meter(_, percent, _, _, _): "\(plain(percent.rounded()))%"
        case let .bars(parts, _, _, _), let .parts(parts): parts.map { "\($0.name) \(plain($0.value.rounded()))" }.joined(separator: ", ")
        case let .button(button): button.title
        case .stack, .card, .grid, .over: inside.map(\.spoken).filter { !$0.isEmpty }.joined(separator: " ")
        case let .sized(view, _, _), let .padded(view, _), let .hover(view, _), let .pressable(view, _): view.spoken
        case let .fits(views, _): views.first?.spoken ?? ""
        case let .trouble(problem): problem
        case .icon, .chart, .timeline, .shape, .divider, .spacer, .hidden: ""
        }
    }

    /// Whether nothing at all is on screen.
    public var isHidden: Bool {
        switch self {
        case .hidden: true
        case let .stack(_, parts, _, _), let .grid(parts, _), let .over(parts), let .fits(parts, _): parts.allSatisfy(\.isHidden)
        case let .sized(view, _, _), let .padded(view, _), let .hover(view, _), let .pressable(view, _): view.isHidden
        default: false
        }
    }
}

/// Something a program would like done outside. A program can only describe it.
public struct Request: Hashable, Sendable, Codable {
    public let action: String
    public let arguments: [String: String]
}

extension Request: CustomStringConvertible {
    public var description: String { "\(action)(\(arguments.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")))" }
}

extension View: CustomStringConvertible {
    public var description: String {
        func mark(_ tone: Tone) -> String { tone == .normal ? "" : " (\(tone.name))" }
        func all(_ parts: [View]) -> String { parts.map(\.description).joined(separator: " ") }
        return switch self {
        case let .label(text, _, tone): "[\(text)]\(mark(tone))"
        case let .icon(name, tone): "{\(name)}\(mark(tone))"
        case let .drawing(drawing, says, tone): "drawing(\(says.isEmpty ? String(drawing.path.prefix(12)) : says))\(mark(tone))"
        case let .meter(shape, percent, tone, tick, then):
            "\(shape.rawValue) \(plain(percent))%\(then.map { " to \(plain($0))%" } ?? "")\(tick.map { " against \(plain($0))%" } ?? "")\(mark(tone))"
        case let .chart(values, tone): "chart of \(values.count)\(mark(tone))"
        case let .bars(parts, tone, level, _): "bars of \(parts.count)\(level.map { " against \(plain($0))" } ?? "")\(mark(tone))"
        case let .parts(parts): "parts(\(parts.map { "\($0.name) \(plain($0.value))" }.joined(separator: ", ")))"
        case let .timeline(blocks, tone): "timeline of \(blocks.count)\(mark(tone))"
        case let .button(button): "<\(button.title)>"
        case let .pressable(view, _): "<\(view)>"
        case let .stack(axis, parts, gap, align): "\(axis.rawValue)\(gap.map { " \(plain($0)) apart" } ?? "")\(align.map { " by \($0.rawValue)" } ?? "")(\(all(parts)))"
        case let .shape(form, tone): "\(form.rawValue)\(mark(tone))"
        case let .padded(view, points): "\(plain(points)) around(\(view))"
        case let .card(parts, active): "\(active ? "active card" : "card")(\(all(parts)))"
        case let .grid(parts, across): "grid of \(across)(\(all(parts)))"
        case let .over(parts): "over(\(all(parts)))"
        case let .sized(view, width, height): "sized(\(view)\(width.map { " \(plain($0)) wide" } ?? "")\(height.map { " \(plain($0)) high" } ?? ""))"
        case let .fits(views, _): "fits(\(views.map(\.description).joined(separator: " | ")))"
        case let .hover(view, detail): "\(view) opens(\(detail))"
        case .divider: "divider"
        case .spacer: "spacer"
        case let .hidden(reason): "hidden: \(reason)"
        case let .trouble(problem): "TROUBLE \(problem)"
        }
    }
}
