import HubbarProgram
import SwiftUI

/// What a program shows on one surface, in hubbar's own type, colors and space. It gets a value and
/// hands back presses, so drawing it, live or in a picture, can't change the program.
public struct SurfaceView: SwiftUI.View {
    /// Where it is drawn. The menu bar is one short line, so a problem there is a sign and not a
    /// sentence; what it says is in the item's tooltip.
    public enum Place: Sendable { case bar, menu }

    private let view: HubbarProgram.View
    private let place: Place
    private let press: (HubbarProgram.View.Button) -> Void

    public init(_ view: HubbarProgram.View, in place: Place, press: @escaping (HubbarProgram.View.Button) -> Void = { _ in }) {
        self.view = view
        self.place = place
        self.press = press
    }

    public var body: some SwiftUI.View {
        Part(view: view, place: place, isInRow: false, at: [], press: press)
            .font(Scale.body)
            .monospacedDigit()
            .fixedSize(horizontal: place == .bar, vertical: place == .bar)
    }
}

/// Looking at what is drawn instead of using it: a click picks the part under it.
struct Picking {
    /// The part that is picked, as `Drawn` counts them.
    let picked: [Int]?
    let pick: ([Int]) -> Void
}

extension EnvironmentValues { @Entry var picking: Picking? }

private struct Part: SwiftUI.View {
    let view: HubbarProgram.View
    let place: SurfaceView.Place
    let isInRow: Bool
    /// Which part of the surface it is: a place in `View.inside` for each step in.
    let at: [Int]
    @Environment(\.picking) private var picking
    let press: (HubbarProgram.View.Button) -> Void

    var body: some SwiftUI.View {
        if let picking, view.isPicked { face.modifier(Picks(isPicked: picking.picked == at, words: view.spoken) { picking.pick(at) }) } else { face }
    }

    @ViewBuilder private var face: some SwiftUI.View {
        switch view {
        case let .label(text, style, tone):
            Text(verbatim: text).font(style.font).foregroundStyle(tone.text).contentTransition(.numericText()).smoothly(value: text)
                .lineLimit(place == .bar || isInRow ? 1 : nil)
        case let .icon(name, tone): Image(systemName: name).font(Scale.small).foregroundStyle(tone.text).accessibilityHidden(true)
        case let .drawing(drawing, says, tone): DrawingView(drawing).foregroundStyle(tone.text).accessibilityLabel(Text(verbatim: says)).accessibilityHidden(says.isEmpty)
        case let .meter(shape, percent, tone, mark, then):
            Group {
                switch shape {
                case .bar:
                    ZStack {
                        if let then, then > percent { Meter(value: then / 100, color: Palette.soft(tone.fill)) }
                        Meter(value: percent / 100, tick: mark.map { $0 / 100 }, color: tone.fill, track: then.map { $0 > percent } == true ? .clear : Palette.track)
                    }
                    .frame(minWidth: 40)
                case .ring: Ring(value: percent / 100, color: tone.fill, size: place == .bar ? 12 : 14, tick: mark.map { $0 / 100 }, then: then.map { $0 / 100 })
                }
            }
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "\(Int(percent.rounded()))%"))
        case let .chart(values, tone):
            if values.count > 1 {
                Sparkline(values: values, color: tone.fill).frame(minWidth: 40).frame(height: place == .bar ? 14 : 30)
            } else {
                Text("Not enough readings yet").font(Scale.small).foregroundStyle(Palette.caption).frame(height: 30)
            }
        case let .bars(parts, tone, level, done): Bars(parts: parts, color: tone.fill, level: level, done: done, small: place == .bar)
        case let .parts(parts): Shares(parts: parts, small: place == .bar)
        case let .timeline(blocks, tone): Timeline(blocks: blocks, color: tone == .quiet ? Palette.caption : tone.fill).frame(minWidth: 40, idealHeight: 20, maxHeight: place == .bar ? 14 : 20).accessibilityHidden(true)
        case let .button(button): Button(button.title) { press(button) }.buttonStyle(PressStyle())
        // What asks for something is not pressed by accident while looking.
        case let .pressable(view, button) where picking != nil && button.asks != nil: part(view, 0, isInRow: isInRow)
        case let .pressable(view, button): Button { press(button) } label: { part(view, 0, isInRow: isInRow).environment(\.picking, nil) }.buttonStyle(FaceStyle()).accessibilityLabel(Text(verbatim: button.title))
        case let .stack(.row, parts, gap, align): HStack(alignment: align?.vertical ?? .center, spacing: gap.map { CGFloat($0) } ?? (isInRow ? Scale.line : Scale.gap)) { each(parts, isInRow: true) }
        case let .stack(.column, parts, gap, align): VStack(alignment: align?.horizontal ?? .leading, spacing: gap.map { CGFloat($0) } ?? Scale.gap) { each(parts) }
        case let .stack(.columns, parts, gap, align):
            HStack(alignment: align?.vertical ?? .top, spacing: gap.map { CGFloat($0) } ?? Scale.gap * 2) {
                ForEach(Array(parts.enumerated()).filter { !$0.element.isHidden }, id: \.offset) { index, view in part(view, index).frame(minWidth: Part.width(of: view), maxWidth: .infinity, alignment: .leading) }
            }
        case let .card(parts, active):
            VStack(alignment: .leading, spacing: Scale.gap + 2) { each(parts) }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.045)))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.used.opacity(active ? 0.6 : 0), lineWidth: 1) }
        case let .grid(parts, across):
            let seen = parts.enumerated().filter { !$0.element.isHidden }
            Grid(alignment: .topLeading, horizontalSpacing: Scale.gap + 4, verticalSpacing: Scale.gap + 4) {
                ForEach(Array(stride(from: 0, to: seen.count, by: across)), id: \.self) { start in
                    GridRow { ForEach(start ..< min(start + across, seen.count), id: \.self) { part(seen[$0].element, seen[$0].offset).frame(maxWidth: .infinity, alignment: .leading) } }
                }
            }
        case let .over(parts):
            // Shapes at the back take the room of what lies on them, not all there is.
            let back = parts.prefix { if case .shape = $0 { true } else { false } }
            if back.count == parts.count { ZStack { each(parts) } } else {
                ZStack { each(Array(parts.dropFirst(back.count)), from: back.count, isInRow: isInRow) }.background { ZStack { each(Array(back)) } }
            }
        case let .shape(form, tone): form.drawn(tone == .quiet ? Palette.track : tone.fill)
        case let .padded(view, points): part(view, 0, isInRow: isInRow).padding(CGFloat(points))
        case let .sized(view, width, height): part(view, 0, isInRow: isInRow).frame(width: width.map { CGFloat($0) }, height: height.map { CGFloat($0) }, alignment: .leading)
        case let .fits(views, within):
            ViewThatFits(in: .horizontal) { ForEach(Array(views.enumerated()), id: \.offset) { part($0.element, $0.offset, isInRow: isInRow).fixedSize(horizontal: place == .bar, vertical: false) } }
                .frame(maxWidth: within.map { CGFloat($0) }, alignment: .leading)
                .fixedSize(horizontal: place == .bar && within == nil, vertical: false)
        case let .hover(view, detail): part(view, 0, isInRow: isInRow).modifier(OpensBeside(detail: detail, isOn: place == .menu, lights: { if case .pressable = view { false } else { true } }()))
        case .divider: Divider()
        case .spacer: Spacer(minLength: 0)
        case .hidden: EmptyView()
        case let .trouble(problem):
            if place == .bar {
                Image(systemName: "exclamationmark.triangle.fill").font(Scale.small).foregroundStyle(Palette.tight)
                    .accessibilityLabel(Text(verbatim: problem))
            } else {
                Label { Text(verbatim: problem.words).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.tight) }
                    .font(Scale.small).foregroundStyle(Palette.caption).help(problem)
            }
        }
    }

    /// The least a column needs: room for every column inside it.
    private static func width(of view: HubbarProgram.View) -> CGFloat {
        func across(_ view: HubbarProgram.View) -> Int {
            if case let .stack(.columns, parts, _, _) = view { return max(1, parts.filter { !$0.isHidden }.reduce(0) { $0 + across($1) }) }
            return view.inside.map(across).max() ?? 1
        }
        let count = CGFloat(across(view))
        return count * 210 + (count - 1) * Scale.gap * 2
    }

    /// What is hidden takes no room, also not the space beside it.
    private func each(_ parts: [HubbarProgram.View], from first: Int = 0, isInRow: Bool = false) -> some SwiftUI.View {
        ForEach(Array(parts.enumerated()).filter { !$0.element.isHidden }, id: \.offset) { part($0.element, first + $0.offset, isInRow: isInRow) }
    }

    private func part(_ view: HubbarProgram.View, _ index: Int, isInRow: Bool = false) -> Part { Part(view: view, place: place, isInRow: isInRow, at: at + [index], press: press) }
}

private struct Picks: ViewModifier {
    let isPicked: Bool
    let words: String
    let pick: () -> Void
    @State private var isOver = false

    func body(content: Content) -> some SwiftUI.View {
        content
            .background { RoundedRectangle(cornerRadius: 5).fill(isPicked ? Palette.picked : Color.primary.opacity(isOver ? 0.09 : 0)).padding(.horizontal, -4).padding(.vertical, -2) }
            .contentShape(.rect)
            .onHover { isOver = $0 }
            .onTapGesture(perform: pick)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: words))
            .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, pick)
    }
}

private extension HubbarProgram.View {
    /// Whether it says something of its own that someone can ask about.
    var isPicked: Bool {
        switch self {
        case .label, .icon, .drawing, .meter, .chart, .bars, .parts, .timeline, .button, .trouble: true
        default: false
        }
    }
}

/// Columns named after their rows. Pointing at one reads it.
private struct Bars: SwiftUI.View {
    let parts: [HubbarProgram.View.Part]
    let color: Color
    let level: Double?
    let done: Double?
    let small: Bool
    @State private var picked: Int?

    var body: some SwiftUI.View {
        if parts.isEmpty {
            Text("Nothing yet").font(Scale.small).foregroundStyle(Palette.caption)
        } else {
            let series = Series(values: parts.map(\.value), color: color, average: level, done: done, labels: parts.map(\.name), points: parts.map { .init(title: $0.name, value: $0.value.formatted(.number.precision(.fractionLength(0 ... 1)))) })
            Columns(series: series, small: small, labels: !small, picked: small ? nil : $picked)
                .frame(minWidth: small ? 30 : 60).frame(height: small ? 14 : 54)
        }
    }
}

/// A block for each time, standing on the same line.
private struct Timeline: SwiftUI.View {
    let blocks: [HubbarProgram.View.Block]
    let color: Color

    var body: some SwiftUI.View {
        Canvas { context, size in
            var path = Path()
            for block in blocks {
                // What follows another stays apart from it, and what is very short or low can still be seen.
                let width = max(1, (block.end - block.start) * size.width), gap: CGFloat = width > 4 && size.height > 4 ? 1 : 0, height = max(1, block.height * size.height)
                path.addRoundedRect(in: CGRect(x: block.start * size.width, y: size.height - height, width: width - gap, height: height), cornerSize: CGSize(width: min(1, height / 2), height: min(1, height / 2)))
            }
            context.fill(path, with: .color(color))
        }
    }
}

/// One bar cut in shares, with the name of each under it.
private struct Shares: SwiftUI.View {
    let parts: [HubbarProgram.View.Part]
    let small: Bool

    /// The palette ends in a grey, so what comes after it gets lighter to stay apart.
    private static func color(_ place: Int) -> Color { Palette.series(place).opacity(place < 4 ? 1 : max(0.25, 1 - 0.25 * Double(place - 3))) }

    var body: some SwiftUI.View {
        let total = max(parts.reduce(0) { $0 + max(0, $1.value) }, .leastNonzeroMagnitude)
        let segments = parts.enumerated().map { SegmentBar.Segment(id: $1.name, value: max(0, $1.value) / total * 100, color: Self.color($0)) }
        VStack(alignment: .leading, spacing: Scale.line) {
            SegmentBar(segments: segments).frame(minWidth: 40)
            if !small {
                ForEach(segments) { segment in
                    HStack(spacing: Scale.line) {
                        Circle().fill(segment.color).frame(width: 6, height: 6)
                        Text(verbatim: segment.id).lineLimit(1)
                        Spacer(minLength: Scale.gap)
                        Text(verbatim: segment.text)
                    }
                    .font(Scale.small).foregroundStyle(Palette.caption)
                }
            }
        }
    }
}

// MARK: What opens beside

/// The one panel beside a program's menu, for whichever part the pointer rests on.
@MainActor @Observable
final class BesideState {
    static let openDelay = Duration.milliseconds(120)
    static let closeDelay = Duration.milliseconds(150)
    /// How long the pointer rests on another part before the panel follows, so a sweep over a list
    /// draws only where it ends.
    static let settleDelay = Duration.milliseconds(50)

    private(set) var shown: (part: UUID, detail: HubbarProgram.View, frame: CGRect)?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var isClosed = false

    func enter(_ part: UUID, _ detail: HubbarProgram.View, _ frame: CGRect) {
        if isClosed { return }
        pending?.cancel()
        if shown?.part == part { return }
        wait(shown == nil ? Self.openDelay : Self.settleDelay) { $0.shown = (part, detail, frame) }
    }

    func leave() {
        pending?.cancel()
        wait(Self.closeDelay) { $0.shown = nil }
    }

    /// The menu closes. The pointer may leave no part then, and still enter one while the menu fades
    /// out, so nothing opens anymore: a menu is drawn anew each time it opens.
    func close() {
        isClosed = true
        pending?.cancel()
        shown = nil
    }

    /// The detail changed while it is open.
    func update(_ part: UUID, _ detail: HubbarProgram.View) { if let shown, shown.part == part { self.shown = (part, detail, shown.frame) } }

    private func wait(_ time: Duration, _ change: @escaping (BesideState) -> Void) {
        pending = Task { [weak self] in
            try? await Task.sleep(for: time)
            if !Task.isCancelled, let self { change(self) }
        }
    }
}

private extension EnvironmentValues { @Entry var beside: BesideState? }

extension EnvironmentValues {
    /// Drawn off screen, where nothing opens and no window can be asked for.
    @Entry var isPicture = false
}

/// The space a part's place in the menu is measured in.
private let hoverHostSpace = "programMenu"

private struct OpensBeside: ViewModifier {
    let detail: HubbarProgram.View
    let isOn: Bool
    /// Whether it lights up while its detail is open. What can be pressed does so already.
    let lights: Bool
    @Environment(\.beside) private var beside
    @State private var part = UUID()
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some SwiftUI.View {
        if isOn, let beside, !detail.isHidden {
            content
                .background { if lights { Lit(part: part, beside: beside) } }
                .contentShape(Rectangle())
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(hoverHostSpace)) } action: { frame = $0 }
                .onHover { $0 ? beside.enter(part, detail, frame) : beside.leave() }
                .onChange(of: detail) { beside.update(part, detail) }
                .accessibilityHint(Text(verbatim: detail.spoken))
        } else { content }
    }
}

/// A view of its own, as is the anchor below, so that only these are worked out again when the
/// pointer moves on, and not the menu.
private struct Lit: SwiftUI.View {
    let part: UUID
    let beside: BesideState
    var body: some SwiftUI.View { RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(beside.shown?.part == part ? 0.06 : 0)).padding(-5) }
}

struct Beside: SwiftUI.View {
    let state: BesideState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some SwiftUI.View { BesideAnchor(shown: state.shown, animates: !reduceMotion, menuCloses: state.close) }
}

/// What opens beside a menu, as the panel and a picture show it.
struct BesideView: SwiftUI.View {
    let detail: HubbarProgram.View
    var body: some SwiftUI.View { SurfaceView(detail, in: .menu).padding(Scale.block - 4).frame(minWidth: 200, maxWidth: 360, alignment: .leading).fixedSize() }
}

private struct BesideAnchor: NSViewRepresentable {
    let shown: (part: UUID, detail: HubbarProgram.View, frame: CGRect)?
    let animates: Bool
    let menuCloses: () -> Void

    func makeNSView(context: Context) -> AnchorView { AnchorView(menuCloses: menuCloses) }

    func updateNSView(_ view: AnchorView, context: Context) {
        guard let shown, let window = view.window else { return view.panel.hide(animated: animates) }
        // Another part's detail starts afresh. Kept, its texts would roll from what the last one said.
        let detail = AnyView(BesideView(detail: shown.detail).id(shown.part))
        view.panel.show(detail, level: window.convertToScreen(view.convert(shown.frame, to: nil)).midY, beside: window.frame, animated: animates, glides: false)
    }

    static func dismantleNSView(_ view: AnchorView, coordinator: ()) { view.panel.hide(animated: false) }

    final class AnchorView: NSView {
        let panel = HoverPanel()
        private let menuCloses: () -> Void
        override var isFlipped: Bool { true }

        init(menuCloses: @escaping () -> Void) {
            self.menuCloses = menuCloses
            super.init(frame: .zero)
            NotificationCenter.default.addObserver(self, selector: #selector(popoverWillClose), name: NSPopover.willCloseNotification, object: nil)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() { if window == nil { panel.hide(animated: false) } }

        @objc private func popoverWillClose(_ notification: Notification) {
            if let menu = (notification.object as? NSPopover)?.contentViewController?.viewIfLoaded, isDescendant(of: menu) { menuCloses() }
        }
    }
}

private extension String {
    /// A problem without the word that marks it for agents.
    var words: String { ["FAILED ", "MISSING "].first(where: hasPrefix).map { String(dropFirst($0.count)) } ?? self }
}

private extension HubbarProgram.View.Align {
    var vertical: VerticalAlignment { switch self { case .start: .top case .center: .center case .end: .bottom } }
    var horizontal: HorizontalAlignment { switch self { case .start: .leading case .center: .center case .end: .trailing } }
}

private extension HubbarProgram.View.Form {
    @ViewBuilder func drawn(_ color: Color) -> some SwiftUI.View {
        switch self {
        case .circle: Circle().fill(color)
        case .capsule: Capsule().fill(color)
        case .plate: RoundedRectangle(cornerRadius: 6).fill(color)
        case .rectangle: Rectangle().fill(color)
        }
    }
}

private extension HubbarProgram.View.Tone {
    private static func own(_ color: UInt32) -> Color {
        Color(red: Double(color >> 16 & 0xFF) / 255, green: Double(color >> 8 & 0xFF) / 255, blue: Double(color & 0xFF) / 255)
    }

    var text: Color {
        switch self {
        case let .color(color): Self.own(color)
        case .normal: .primary
        case .quiet: Palette.caption
        case .accent: Palette.used
        case .warning: Palette.tightText
        case .critical: Palette.out
        }
    }

    var fill: Color {
        switch self {
        case let .color(color): Self.own(color)
        case .normal, .accent: Palette.used
        case .quiet: Palette.series(3)
        case .warning: Palette.tight
        case .critical: Palette.out
        }
    }
}

private extension HubbarProgram.View.Style {
    var font: Font {
        switch self {
        case .body: Scale.body
        case .small: Scale.small
        case .strong: Scale.body.weight(.semibold)
        case .number: Scale.number
        case .title: Scale.hero
        }
    }
}

/// Drawn in SwiftUI alone, so a picture made off screen shows the same button as the menu.
private struct PressStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some SwiftUI.View {
        configuration.label
            .font(Scale.small.weight(.medium))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(configuration.isPressed ? 0.18 : isHovered ? 0.13 : 0.08)))
            .contentShape(.rect(cornerRadius: 6))
            .onHover { isHovered = $0 }
    }
}

/// A view that can be pressed as a whole: it lights up under the pointer, and is otherwise as it was drawn.
private struct FaceStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some SwiftUI.View {
        configuration.label
            .contentShape(.rect(cornerRadius: 6))
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(configuration.isPressed ? 0.12 : isHovered ? 0.06 : 0)).padding(-3))
            .onHover { isHovered = $0 }
    }
}

/// Something the person has to say yes to before it is done.
public struct ProgramQuestion: Hashable, Sendable {
    public let words: String

    public init(_ words: String) { self.words = words }
}

/// What opens under a program's menu bar item.
public struct ProgramMenu: SwiftUI.View {
    private let view: HubbarProgram.View?
    /// What is wrong with the program itself, over what it last showed.
    private let problem: String?
    private let question: ProgramQuestion?
    private let answer: (Bool) -> Void
    private let press: (HubbarProgram.View.Button) -> Void
    private let controls: Controls?
    private let tallest: CGFloat?
    @State private var beside = BesideState()
    @Environment(\.isPicture) private var isPicture

    /// What the buttons under a menu do. Without them there are none, as in a picture of only the menu.
    public struct Controls {
        let lookInto: () -> Void, refresh: () -> Void, quit: () -> Void, close: () -> Void

        public init(lookInto: @escaping () -> Void, refresh: @escaping () -> Void, quit: @escaping () -> Void, close: @escaping () -> Void) {
            self.lookInto = lookInto
            self.refresh = refresh
            self.quit = quit
            self.close = close
        }
    }

    public init(_ view: HubbarProgram.View?, problem: String? = nil, question: ProgramQuestion? = nil, controls: Controls? = nil, tallest: CGFloat? = nil, answer: @escaping (Bool) -> Void = { _ in }, press: @escaping (HubbarProgram.View.Button) -> Void = { _ in }) {
        self.view = view
        self.problem = problem
        self.question = question
        self.controls = controls
        self.tallest = tallest
        self.answer = answer
        self.press = press
    }

    public var body: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 0) {
            // Only what the program shows scrolls, so the buttons can always be reached.
            if let tallest {
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView { content }
                }
                .frame(maxHeight: tallest - (controls == nil ? 0 : MenuFooter.height))
            } else { content }
            if let controls { MenuFooter(lookInto: controls.lookInto, refresh: controls.refresh, quit: controls.quit) }
        }
        .background { if let controls, !isPicture { MenuKeys { pressed($0, controls) } } }
    }

    private func pressed(_ key: MenuKey, _ controls: Controls) {
        switch key {
        case .lookInto: controls.lookInto()
        case .refresh: controls.refresh()
        case .quit: controls.quit()
        case .close: controls.close()
        }
    }

    private var content: some SwiftUI.View {
        VStack(alignment: .leading, spacing: Scale.gap + 4) {
            if let problem { SurfaceView(.trouble(problem), in: .menu) }
            if let question { ask(question) }
            if let view { SurfaceView(view, in: .menu, press: press) } else if problem == nil { Text("This item has no menu").foregroundStyle(Palette.caption) }
        }
        .padding(Scale.block - 4)
        .frame(minWidth: 260, alignment: .leading)
        .coordinateSpace(.named(hoverHostSpace))
        .environment(\.beside, beside)
        .background { if !isPicture { Beside(state: beside) } }
    }

    private func ask(_ question: ProgramQuestion) -> some SwiftUI.View {
        VStack(alignment: .leading, spacing: Scale.gap) {
            Text(verbatim: question.words).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Scale.gap) {
                Button("Do it") { answer(true) }.buttonStyle(PressStyle())
                Button("Cancel") { answer(false) }.buttonStyle(PressStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.tight.opacity(0.14)))
    }
}
