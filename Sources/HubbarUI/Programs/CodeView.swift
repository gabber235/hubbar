import HubbarProgram
import SwiftUI

/// A program to read: its text in color, with what every name holds behind its line, the cases that
/// were not taken faded, and every word that comes from somewhere a way to get there.
struct CodeView: SwiftUI.View {
    static let space = "code"

    let program: ProgramText
    let graph: HubbarProgram.Graph
    let frame: Frame
    let stop: ProgramsModel.Stop
    let model: ProgramsModel
    private var pointer: CodePointer { model.pointer }

    private var focus: CodeMark? {
        if case let .word(mark) = stop.origin { graph.now(mark) ?? mark } else { nil }
    }

    var body: some SwiftUI.View {
        let focus = focus
        let file = focus?.place.file ?? program.name + ".hub"
        let page = CodePage(program: program, graph: graph, frame: frame, file: file, calls: focus?.calls ?? [], entry: stop.entry)
        VStack(alignment: .leading, spacing: 0) {
            if file != program.name + ".hub" { Text(verbatim: "From the library \(file.dropLast(".hub".count))").font(Scale.small).foregroundStyle(Palette.caption).padding(.horizontal, Scale.block).padding(.top, Scale.gap) }
            ScrollViewReader { reader in
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(page.lines) { line in
                            LineView(line: line, isFocus: line.number == focus?.place.line, pointer: pointer, canAdjust: !model.isLookingBack && file == program.name + ".hub", follow: { model.follow($0, stop.entry) }, adjust: { model.adjust($0, to: $1) }).id(line.number)
                        }
                    }
                    .padding(.vertical, Scale.gap)
                    .frame(minWidth: page.width, alignment: .leading)
                }
                .defaultScrollAnchor(.topLeading)
                .task(id: stop) { if let line = focus?.place.line { reader.scrollTo(line, anchor: .init(x: 0, y: 0.4)) } }
            }
            // Another file starts at its own top.
            .id(file)
        }
        .coordinateSpace(.named(Self.space))
        .overlay(alignment: .topLeading) { GeometryReader { room in
            CodeCard(pointer: pointer, page: page, room: room.size, follow: { model.follow($0, stop.entry) }, look: { model.look(at: $0) }, connect: model.connections == nil ? nil : { pointer.close(); model.connect($0) })
        } }
        .clipped()
        .onChange(of: stop) { pointer.close() }
    }
}

/// The word the pointer rests on. A state of its own, so moving over the code draws only the card.
@MainActor @Observable
public final class CodePointer {
    private(set) var over: (mark: CodeMark, at: CGPoint)?
    @ObservationIgnored private var pending: Task<Void, Never>?

    func enter(_ mark: CodeMark, at point: CGPoint) {
        if over?.mark == mark { pending?.cancel(); return }
        wait(over == nil ? 220 : 90) { $0.over = (mark, point) }
    }

    /// The card stays while the pointer is on its way to it, and on it.
    func stay() { pending?.cancel() }
    func leave() { wait(220) { $0.over = nil } }
    func close() { pending?.cancel(); over = nil }
    /// Without waiting, for a picture.
    public func show(_ mark: CodeMark, at point: CGPoint) { over = (mark, point) }

    private func wait(_ milliseconds: Int, _ change: @escaping (CodePointer) -> Void) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(milliseconds))
            if !Task.isCancelled, let self { change(self) }
        }
    }
}

// MARK: What is on the page

/// One file of a program with everything that is shown on it, worked out before it is drawn.
struct CodePage {
    struct Piece: Identifiable {
        let id: Int
        let words: [CodeWord]
        let mark: CodeMark?
        let knob: Knob?
        let isFaded: Bool
    }

    struct Line: Identifiable {
        let number: Int
        let pieces: [Piece]
        /// What the name on this line holds.
        let value: String?
        let isTrouble: Bool
        /// Whether a choice took the case that ends here.
        let isTaken: Bool
        var id: Int { number }
    }

    let lines: [Line]
    let width: CGFloat
    let graph: HubbarProgram.Graph
    private let frame: Frame
    private let calls: [Place]
    private let entry: EntryPath

    init(program: ProgramText, graph: HubbarProgram.Graph, frame: Frame, file: String, calls: [Place], entry: EntryPath) {
        (self.graph, self.frame, self.calls, self.entry) = (graph, frame, calls, entry)
        struct Spot: Hashable { let line: Int, column: Int }
        // The use someone came from says what a function's words hold; the rest of the file is about itself.
        func rank(_ mark: CodeMark) -> Int { (mark.calls == calls ? 4 : mark.calls.isEmpty ? 2 : 0) + (mark.definition == nil ? 0 : 1) }
        let marks = graph.code.reduce(into: [Spot: CodeMark]()) { found, mark in
            guard mark.place.file == file else { return }
            let spot = Spot(line: mark.place.line, column: mark.place.column)
            if found[spot].map({ rank($0) < rank(mark) }) ?? true { found[spot] = mark }
        }
        let knobs = file == program.name + ".hub" ? Dictionary(program.knobs.map { (Spot(line: $0.line, column: $0.column), $0) }) { first, _ in first } : [:]
        var faded: [(from: Place, to: Place)] = [], taken: Set<Int> = []
        for mark in marks.values where mark.calls == calls || mark.calls.isEmpty {
            guard case let .choice(cases) = mark.kind, let entry = graph.closest(mark, to: entry, in: frame)?.path, let one = graph.taken(mark, entry, in: frame) else { continue }
            for (index, other) in cases.enumerated() where index != one { faded.append((other.start, other.end)) }
            if cases[one].start.line != mark.place.line { taken.insert(cases[one].end.line) }
        }
        func isFaded(_ line: Int, _ column: Int) -> Bool {
            faded.contains { ($0.from.line, $0.from.column) <= (line, column) && (line, column) <= ($0.to.line, $0.to.column + $0.to.length - 1) }
        }
        let source = program.lines(of: file)
        lines = source.enumerated().map { index, words in
            let number = index + 1
            var pieces: [Piece] = [], plain: [CodeWord] = []
            func close() {
                guard let first = plain.first else { return }
                pieces.append(Piece(id: first.column, words: plain, mark: nil, knob: nil, isFaded: isFaded(number, first.column)))
                plain = []
            }
            for word in words {
                let spot = Spot(line: number, column: word.column)
                let mark = marks[spot], knob = knobs[spot]
                guard mark != nil || knob != nil else {
                    if let last = plain.last, isFaded(number, last.column) != isFaded(number, word.column) { close() }
                    plain.append(word)
                    continue
                }
                close()
                pieces.append(Piece(id: word.column, words: [word], mark: mark, knob: knob, isFaded: isFaded(number, word.column)))
            }
            close()
            // One name for a line. A line that gives several has them under the pointer.
            let named = words.compactMap { marks[Spot(line: number, column: $0.column)] }.filter { $0.isDefined && ($0.calls == calls || $0.calls.isEmpty) }
            let found = named.count == 1 ? graph.closest(named[0], to: entry, in: frame) : nil
            let reading = found?.reading
            var value = reading?.short
            switch reading {
            case .known(.view)?: value = nil
            case .known(.reply)?: value = named[0].node.flatMap { graph.age($0, in: frame) }.map { "read \($0.asAge) before" }
            default: break
            }
            // Which entry it is of, when no one said which to look at.
            if entry.isEmpty, let name = found?.path.last, value != nil, value != name { value = "\(name): \(value ?? "")" }
            return Line(number: number, pieces: pieces, value: value.map { $0.count > 60 ? $0.prefix(60) + "…" : $0 }, isTrouble: reading?.isTrouble == true, isTaken: taken.contains(number))
        }
        width = CGFloat(source.map { $0.reduce(0) { $0 + $1.text.count } }.max() ?? 0) * 7.3 + 260
    }

    /// Whether what a word holds can be told here. A function read on its own holds nothing yet.
    func isHere(_ mark: CodeMark) -> Bool { mark.calls == calls || mark.calls.isEmpty }

    func reading(_ mark: CodeMark) -> (path: EntryPath, reading: HubbarProgram.Reading)? { isHere(mark) ? graph.closest(mark, to: entry, in: frame) : nil }

    func others(_ mark: CodeMark) -> [(path: EntryPath, reading: HubbarProgram.Reading)] {
        guard let shown = reading(mark) else { return [] }
        return graph.readings(of: mark, in: frame).filter { $0.path != shown.path }
    }

    func leads(_ mark: CodeMark) -> Bool { graph.origin(of: mark) != nil }
    func age(_ mark: CodeMark) -> Double? { mark.node.flatMap { graph.age($0, in: frame) } }
}

extension HubbarProgram.Graph {
    /// What a word holds for the entry that is looked into, or for the first there is.
    func closest(_ mark: CodeMark, to entry: EntryPath, in frame: Frame) -> (path: EntryPath, reading: HubbarProgram.Reading)? {
        let all = readings(of: mark, in: frame)
        return all.first { entry.starts(with: $0.path) || $0.path.starts(with: entry) && !entry.isEmpty } ?? all.first { $0.path.last == entry.last } ?? all.first
    }

    func mark(of node: NodeID, isChoice: Bool) -> CodeMark? {
        code.filter { if $0.node == node, case .choice = $0.kind { isChoice } else { false } }.min { $0.calls.count < $1.calls.count }
    }
}

// MARK: Drawing it

private struct LineView: SwiftUI.View {
    let line: CodePage.Line
    let isFocus: Bool
    let pointer: CodePointer
    let canAdjust: Bool
    let follow: (CodeMark) -> Void
    let adjust: (Knob, String) -> Void

    var body: some SwiftUI.View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: "\(line.number)").foregroundStyle(Palette.caption.opacity(0.7)).frame(width: 40, alignment: .trailing).padding(.trailing, 14).accessibilityHidden(true)
            ForEach(line.pieces) { piece in PieceView(piece: piece, pointer: pointer, canAdjust: canAdjust, follow: follow, adjust: adjust) }
            if let value = line.value { note(value, line.isTrouble ? Palette.out : Palette.used) }
            if line.isTaken { note("this one", Palette.used) }
        }
        .font(CodeStyle.font)
        .lineLimit(1)
        .fixedSize()
        .padding(.vertical, 2.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isFocus ? Palette.picked : .clear)
    }

    private func note(_ words: String, _ color: Color) -> some SwiftUI.View { Text(verbatim: words).font(Scale.small.weight(.semibold)).monospacedDigit().foregroundStyle(color).padding(.leading, 14) }
}

private struct PieceView: SwiftUI.View {
    let piece: CodePage.Piece
    let pointer: CodePointer
    let canAdjust: Bool
    let follow: (CodeMark) -> Void
    let adjust: (Knob, String) -> Void
    @State private var isAdjusting = false
    @State private var isOver = false

    /// A number someone is likely to change. Zero is hardly ever one, and a text shows it under the pointer.
    private func isLevel(_ knob: Knob) -> Bool { (knob.kind == .number || knob.kind == .time) && knob.value != "0" }

    private var text: Text {
        piece.words.reduce(Text(verbatim: "")) { text, word in
            Text("\(text)\(Text(verbatim: word.text).foregroundStyle(CodeStyle.color(word, piece.mark)))")
        }
    }

    var body: some SwiftUI.View {
        let shown = text.opacity(piece.isFaded ? 0.42 : 1)
        if let knob = piece.knob, canAdjust {
            Button { isAdjusting = true } label: { shown.background(alignment: .bottom) { Rectangle().fill(Palette.used.opacity(isOver ? 0.9 : isLevel(knob) ? 0.4 : 0)).frame(height: 1).offset(y: 1) } }
                .buttonStyle(.plain)
                .onHover { isOver = $0 }
                .help("Click to change it")
                .accessibilityLabel(Text(verbatim: "\(knob.name), \(knob.value)"))
                .popover(isPresented: $isAdjusting, arrowEdge: .bottom) {
                    KnobView(knob: knob) { value in
                        isAdjusting = false
                        adjust(knob, value)
                    }
                    .frame(width: 280).padding(12)
                }
        } else if let mark = piece.mark {
            let leads = mark.definition != nil || mark.given != nil
            shown
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(isOver ? 0.1 : 0)))
                .contentShape(.rect)
                .onContinuousHover(coordinateSpace: .named(CodeView.space)) { phase in
                    switch phase {
                    case let .active(point):
                        if !isOver { (isOver, _) = (true, pointer.enter(mark, at: point)) }
                    case .ended: (isOver, _) = (false, pointer.leave())
                    }
                }
                .onTapGesture { if leads { follow(mark) } }
                .accessibilityAddTraits(leads ? .isButton : [])
                .accessibilityAction { if leads { follow(mark) } }
        } else { shown }
    }
}

private enum CodeStyle {
    static let font = Font.system(size: 12, design: .monospaced)
    static func color(_ word: CodeWord, _ mark: CodeMark?) -> Color {
        switch word.kind {
        case .keyword: Palette.keyword
        case .text: Palette.quoted
        case .comment: Palette.caption
        case .name: mark?.kind == .word || mark?.kind == .function ? Palette.call : .primary
        case .number, .symbol, .space: .primary
        }
    }
}

/// What the word under the pointer holds, for every entry, and the way to where that comes from.
private struct CodeCard: SwiftUI.View {
    let pointer: CodePointer
    let page: CodePage
    let room: CGSize
    let follow: (CodeMark) -> Void
    let look: (EntryPath) -> Void
    /// Opens what a source reads; nil where there is no page for it.
    let connect: ((CodeMark) -> Void)?
    @State private var size = CGSize(width: 280, height: 120)

    var body: some SwiftUI.View {
        if let (mark, point) = pointer.over {
            let below = point.y + 14, fits = below + size.height < room.height
            card(mark)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .offset(x: max(8, min(point.x - 12, room.width - size.width - 8)), y: fits ? below : max(8, point.y - size.height - 14))
        }
    }

    private func card(_ mark: CodeMark) -> some SwiftUI.View {
        VStack(alignment: .leading, spacing: Scale.gap) {
            HStack(spacing: 6) {
                Text(verbatim: mark.name.asWords).foregroundStyle(Palette.caption)
                if let entry = page.reading(mark)?.path.last { Text(verbatim: entry).foregroundStyle(Palette.caption) }
            }
            .font(Scale.small)
            if let reading = page.reading(mark)?.reading {
                Text(verbatim: reading.short).font(.system(size: 17, weight: .bold)).monospacedDigit().foregroundStyle(reading.isTrouble ? Palette.out : .primary).lineLimit(4)
                switch reading {
                case let .missing(reason), let .failed(reason): Text(verbatim: reason).font(Scale.small).foregroundStyle(Palette.caption)
                case .known: EmptyView()
                }
                if let age = page.age(mark) { Text(verbatim: "Read \(age.asAge) before").font(Scale.small).foregroundStyle(Palette.caption) }
            } else if !page.isHere(mark) {
                Text("Come here from a place that uses it to see what it holds.").font(Scale.small)
            }
            let others = page.others(mark)
            if !others.isEmpty {
                Divider()
                VStack(spacing: 4) {
                    ForEach(others.prefix(8), id: \.path) { other in
                        // The whole page then tells about that one.
                        Button { look(other.path) } label: {
                            HStack { Text(verbatim: other.path.joined(separator: " › ")).foregroundStyle(Palette.caption); Spacer(minLength: Scale.block); Text(verbatim: other.reading.short).fontWeight(.semibold).monospacedDigit() }.lineLimit(1).contentShape(.rect)
                        }
                        .buttonStyle(.plain).help("Look at this one")
                    }
                    if others.count > 8 { Text(verbatim: "and \(others.count - 8) more").foregroundStyle(Palette.caption).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .font(Scale.small)
            }
            if mark.kind == .word, let word = Word.about(mark.name) {
                Divider()
                Text(verbatim: word.meaning).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(5)
            }
            if let connect, page.graph.connection(of: mark) != nil { Button("Open its connection") { connect(mark) }.controlSize(.small) }
            if page.leads(mark) { Button(mark.given == nil ? "Go to definition" : "Go to where it comes from") { follow(mark) }.controlSize(.small) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(width: 280, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)).shadow(color: .black.opacity(0.25), radius: 12, y: 5))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.14)))
        .onHover { $0 ? pointer.stay() : pointer.leave() }
        .accessibilityElement(children: .contain)
    }
}
