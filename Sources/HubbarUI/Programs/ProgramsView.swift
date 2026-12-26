import HubbarProgram
import SwiftUI

/// The window to look into programs: how what is read leads to what is shown, what every value on
/// the way is and why, now or at a moment in the past, and the written values that can be adjusted.
public struct ProgramsView: SwiftUI.View {
    @Bindable private var model: ProgramsModel

    public init(_ model: ProgramsModel) { self.model = model }

    public var body: some SwiftUI.View {
        HStack(spacing: 0) {
            list.frame(width: 190)
            Divider()
            if let program = model.shown {
                VStack(spacing: 0) {
                    shown(program)
                    Divider()
                    if let graph = program.graph { MapView(graph: graph, frame: program.frame, model: model) } else { broken(program) }
                    if program.graph != nil {
                        Divider()
                        TimeStrip(model: model)
                    }
                }
                Divider()
                SidePanel(program: program, model: model).frame(width: 340)
            } else { empty }
        }
        .font(Scale.body)
        .frame(minWidth: 900, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var list: some SwiftUI.View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.programs) { program in
                    let isChosen = program.name == model.program?.name
                    Button { model.chosen = program.name } label: {
                        HStack(spacing: Scale.gap) {
                            Circle().fill(program.problem == nil ? Palette.used : Palette.out).frame(width: 7, height: 7)
                            Text(verbatim: program.name).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(isChosen ? 0.1 : 0)))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: program.name + (program.problem == nil ? "" : ", has a problem")))
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            .padding(Scale.gap)
        }
    }

    private var empty: some SwiftUI.View {
        VStack(spacing: Scale.gap) {
            Text("No programs yet").font(Scale.number)
            Text(verbatim: "Ask your agent for one, or start with: hubbarctl example machines").foregroundStyle(Palette.caption).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func broken(_ program: ProgramShown) -> some SwiftUI.View {
        VStack(spacing: Scale.gap) {
            Text("This program doesn't run").font(Scale.number)
            Text(verbatim: program.problem ?? "It was not started yet.").foregroundStyle(Palette.caption).multilineTextAlignment(.center).textSelection(.enabled)
        }
        .padding(Scale.block).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// What the menu bar shows of it at this moment.
    private func shown(_ program: ProgramShown) -> some SwiftUI.View {
        HStack(spacing: Scale.block) {
            Text(verbatim: program.name).font(Scale.compact)
            if let frame = program.frame, let graph = program.graph {
                ForEach(graph.items, id: \.self) { item in
                    if let view = frame[Surface.bar + item], !view.isHidden {
                        SurfaceView(view, in: .bar).padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                }
            }
            Spacer(minLength: 0)
            // Without a graph it is told large in the middle instead.
            if let problem = program.problem, program.graph != nil { Text(verbatim: problem).font(Scale.small).foregroundStyle(Palette.out).lineLimit(2).help(problem) }
        }
        .padding(.horizontal, Scale.block).frame(height: 48)
    }
}

// MARK: The map

private struct MapView: SwiftUI.View {
    static let box = CGSize(width: 164, height: 48)
    static let across: CGFloat = 44
    static let down: CGFloat = 14

    let graph: HubbarProgram.Graph
    let frame: Frame?
    let model: ProgramsModel

    var body: some SwiftUI.View {
        let map = graph.map
        let places = Dictionary(uniqueKeysWithValues: map.boxes.map { ($0.id, Self.place(of: $0)) })
        // Once for all boxes: each look at the model goes over every program.
        let chosen = model.box
        let lit = chosen.map(map.behind)
        let size = map.boxes.map(Self.place).reduce(CGRect.zero) { $0.union($1) }.size
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for box in map.boxes {
                        for need in box.needs {
                            guard let from = places[need], let to = places[box.id] else { continue }
                            let isLit = lit?.contains(box.id) == true
                            context.stroke(Self.wire(from, to), with: .color(isLit ? Palette.used : .primary.opacity(lit == nil ? 0.2 : 0.08)), lineWidth: isLit ? 1.8 : 1.2)
                        }
                    }
                }
                .accessibilityHidden(true)
                ForEach(map.boxes) { box in
                    if let place = places[box.id] {
                        BoxView(box: box, readings: frame.map { graph.readings(of: box, in: $0).map { ($0.path, $0.reading) } } ?? [], isChosen: chosen == box.id, isDim: lit.map { !$0.contains(box.id) } ?? false) { model.look(into: box) }
                            .frame(width: place.width, height: place.height)
                            .offset(x: place.minX, y: place.minY)
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .padding(Scale.block)
        }
        .defaultScrollAnchor(.topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.025))
    }

    private static func place(of box: ProgramMap.Box) -> CGRect {
        CGRect(x: CGFloat(box.column) * (Self.box.width + across), y: CGFloat(box.row) * (Self.box.height + down), width: Self.box.width, height: Self.box.height)
    }

    private static func wire(_ from: CGRect, _ to: CGRect) -> Path {
        Path { path in
            let (start, end) = (CGPoint(x: from.maxX, y: from.midY), CGPoint(x: to.minX, y: to.midY))
            let bend = max(24, (end.x - start.x) / 2)
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: start.x + bend, y: start.y), control2: CGPoint(x: end.x - bend, y: end.y))
        }
    }
}

private struct BoxView: SwiftUI.View {
    let box: ProgramMap.Box
    let readings: [(path: EntryPath, reading: HubbarProgram.Reading)]
    let isChosen: Bool
    let isDim: Bool
    let choose: () -> Void

    var body: some SwiftUI.View {
        let words = summary
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: symbol).font(Scale.small).foregroundStyle(box.kind == .value ? Palette.caption : Palette.used)
                    Text(verbatim: box.name).font(Scale.small.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if box.isRepeated { Text(verbatim: "×\(readings.count)").font(Scale.small).foregroundStyle(Palette.caption) }
                }
                Text(verbatim: words.text).font(Scale.small).foregroundStyle(words.isTrouble ? Palette.tightText : Palette.caption).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(isChosen ? Palette.used : .primary.opacity(0.12), lineWidth: isChosen ? 2 : 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isDim ? 0.4 : 1)
        .monospacedDigit()
        .accessibilityLabel(Text(verbatim: "\(box.name), \(words.text)"))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var symbol: String {
        switch box.kind {
        case .source: "antenna.radiowaves.left.and.right"
        case .surface: "menubar.rectangle"
        case .value: "function"
        }
    }

    private var summary: (text: String, isTrouble: Bool) {
        guard !readings.isEmpty else { return ("nothing yet", false) }
        let trouble = readings.contains { if case .failed = $0.reading { true } else { false } }
        let texts = readings.prefix(4).map { ($0.path.last.map { "\($0) " } ?? "") + $0.reading.short }
        return (texts.joined(separator: ", "), trouble)
    }
}

private extension HubbarProgram.Reading {
    /// In a few words, for where room is tight.
    var short: String {
        switch self {
        case .known(.view(let view)): view.isHidden ? "hidden" : view.spoken
        case .missing: "missing"
        case .failed: "failed"
        default: String(description.prefix(80))
        }
    }
}

// MARK: Beside the map

private struct SidePanel: SwiftUI.View {
    let program: ProgramShown
    @Bindable var model: ProgramsModel

    var body: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("", selection: $model.side) { ForEach(ProgramsModel.Side.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).padding(Scale.gap + 4)
            if let problem = model.problem {
                Text(verbatim: problem).font(Scale.small).foregroundStyle(Palette.out).textSelection(.enabled).padding(.horizontal, Scale.gap + 4).padding(.bottom, Scale.gap)
            }
            Divider()
            switch model.side {
            case .why: why
            case .adjust: Adjustments(program: model.program ?? program, model: model)
            case .text:
                ScrollView([.vertical, .horizontal]) {
                    Text(verbatim: program.program?.text ?? "").font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding(Scale.gap + 4).fixedSize()
                }
                .defaultScrollAnchor(.topLeading)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var why: some SwiftUI.View {
        if let graph = program.graph, let frame = program.frame, let id = model.box, let box = graph.map.boxes.first(where: { $0.id == id }) {
            let entries = graph.readings(of: box, in: frame).map(\.path)
            let entry = entries.contains(model.entry) ? model.entry : entries.first
            ScrollView {
                VStack(alignment: .leading, spacing: Scale.gap) {
                    if entries.count > 1 {
                        Picker("Entry", selection: Binding { entry ?? [] } set: { model.look(into: box, $0) }) {
                            ForEach(entries, id: \.self) { Text(verbatim: $0.joined(separator: " › ")).tag($0) }
                        }
                    }
                    if let entry { ReasonView(reason: graph.why(box, entry, in: frame), depth: 0) } else { Text("There are no entries now").foregroundStyle(Palette.caption) }
                }
                .padding(Scale.gap + 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Another box starts folded again, from its top.
            .id("\(id) \(entry ?? [])")
        } else if program.graph != nil {
            Text("Choose a box to see what it is now and why.").foregroundStyle(Palette.caption).padding(Scale.block)
        }
    }
}

/// One step of an explanation, which opens to the steps it comes from.
private struct ReasonView: SwiftUI.View {
    let reason: Reason
    let depth: Int
    @State private var isOpen: Bool

    init(reason: Reason, depth: Int) {
        self.reason = reason
        self.depth = depth
        _isOpen = State(initialValue: depth < 2 || reason.mark == .took || reason.mark == .stuck)
    }

    var body: some SwiftUI.View {
        VStack(alignment: .leading, spacing: 5) {
            Button { isOpen.toggle() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(isOpen ? 90 : 0)).foregroundStyle(Palette.caption).opacity(reason.inside.isEmpty ? 0 : 1)
                    if let sign { Image(systemName: sign.name).font(Scale.small).foregroundStyle(sign.color) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: reason.name ?? reason.work).font(reason.name == nil ? Scale.small : Scale.small.weight(.semibold)).foregroundStyle(reason.mark == .passed ? Palette.caption : .primary)
                        if reason.name != nil { Text(verbatim: reason.work).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(isOpen ? nil : 1) }
                        if let value = reason.value { Text(verbatim: value).font(Scale.small.monospacedDigit()).foregroundStyle(Palette.used).lineLimit(isOpen ? 6 : 1) }
                    }
                    .multilineTextAlignment(.leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(reason.inside.isEmpty)
            if isOpen, !reason.inside.isEmpty {
                VStack(alignment: .leading, spacing: 5) { ForEach(Array(reason.inside.enumerated()), id: \.offset) { ReasonView(reason: $0.element, depth: depth + 1) } }
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1).padding(.leading, 3) }
            }
        }
    }

    private var sign: (name: String, color: Color)? {
        switch reason.mark {
        case .took: ("checkmark.circle.fill", Palette.used)
        case .passed: ("circle", Palette.caption)
        case .stuck: ("questionmark.circle.fill", Palette.tight)
        case .value, .note: nil
        }
    }
}

private struct Adjustments: SwiftUI.View {
    let program: ProgramShown
    let model: ProgramsModel

    var body: some SwiftUI.View {
        let knobs = program.program?.knobs ?? []
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Scale.gap) {
                HStack {
                    Text("Each change applies at once.").font(Scale.small).foregroundStyle(Palette.caption)
                    Spacer()
                    Button("Undo last") { model.undo() }.controlSize(.small)
                }
                if knobs.isEmpty { Text("This program has nothing to adjust by itself.").foregroundStyle(Palette.caption) }
                // By value too, so a field shows what an undo brought back.
                ForEach(knobs) { knob in KnobView(knob: knob) { model.adjust(knob, to: $0) }.id("\(knob.id) \(knob.value)") }
            }
            .padding(Scale.gap + 4)
        }
    }
}

private struct KnobView: SwiftUI.View {
    let knob: Knob
    let change: (String) -> Void
    @State private var value: String

    init(knob: Knob, change: @escaping (String) -> Void) {
        self.knob = knob
        self.change = change
        _value = State(initialValue: knob.value)
    }

    var body: some SwiftUI.View {
        HStack(spacing: Scale.gap) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: knob.name).font(Scale.small).lineLimit(1)
                Text(verbatim: "line \(knob.line)").font(.system(size: 9)).foregroundStyle(Palette.caption)
            }
            Spacer(minLength: Scale.gap)
            if case let .choice(all) = knob.kind {
                Picker(knob.name, selection: Binding { value } set: { change($0) }) { ForEach(all, id: \.self) { Text(verbatim: $0).tag($0) } }.labelsHidden().frame(width: 130)
            } else {
                TextField(knob.name, text: $value).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(knob.kind == .text ? .leading : .trailing)
                    .frame(width: knob.kind == .text ? 170 : 80).onSubmit { change(value) }
            }
        }
        .controlSize(.small)
    }
}

// MARK: Time

private struct TimeStrip: SwiftUI.View {
    @Bindable var model: ProgramsModel

    var body: some SwiftUI.View {
        HStack(spacing: Scale.gap + 4) {
            if model.isLookingBack, let step = model.step {
                Button { model.place = max(0, model.place - 1) } label: { Image(systemName: "chevron.left") }.disabled(model.place == 0).accessibilityLabel("The moment before")
                Slider(value: Binding { Double(model.place) } set: { model.place = Int($0.rounded()) }, in: 0 ... Double(max(1, model.past.count - 1))).accessibilityLabel("Moment")
                Button { model.place = min(model.past.count - 1, model.place + 1) } label: { Image(systemName: "chevron.right") }.disabled(model.place >= model.past.count - 1).accessibilityLabel("The moment after")
                VStack(alignment: .leading, spacing: 1) {
                    Text(Date(timeIntervalSince1970: step.moment.at), format: .dateTime.weekday().hour().minute().second()).font(Scale.small.weight(.semibold)).monospacedDigit()
                    Text(verbatim: step.happened).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1)
                }
                .frame(width: 200, alignment: .leading)
                Button("Back to now") { model.backToNow() }
            } else {
                Circle().fill(Palette.used).frame(width: 7, height: 7)
                Text("Now").font(Scale.small.weight(.semibold))
                Spacer()
                if model.isLoading { ProgressView().controlSize(.small) }
                Button("Look back") { Task { await model.lookBack() } }.disabled(model.isLoading || model.program?.graph == nil)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, Scale.block).frame(height: 46)
    }
}

private extension Simulation.Step {
    var happened: String {
        if let press = moment.press { return "pressed \(press.button)\(press.about.map { " for \($0)" } ?? "")\(frame.refused == nil ? "" : ", which did nothing")" }
        let words = moment.same.union(moment.replies.keys).sorted().map { "\($0) replied" } + moment.failures.keys.sorted().map { "\($0) could not be read" } + (moment.results.isEmpty ? [] : ["an action was answered"])
        return words.isEmpty ? "time passed" : words.joined(separator: ", ")
    }
}
