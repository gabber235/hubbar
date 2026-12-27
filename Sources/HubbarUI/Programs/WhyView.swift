import HubbarProgram
import SwiftUI

/// Why a part of the menu says what it says: the rules that applied, in the author's words, and the
/// values it comes from. Each leads to its place in the code.
struct WhyView: SwiftUI.View {
    let node: NodeID
    let entry: EntryPath
    let graph: HubbarProgram.Graph
    let frame: Frame
    let program: ProgramShown
    let model: ProgramsModel

    var body: some SwiftUI.View {
        let because = graph.because(node, entry, in: frame)
        let rules = own(because)
        ScrollView {
            VStack(alignment: .leading, spacing: Scale.block) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: because.reading.short).font(.system(size: 22, weight: .bold)).monospacedDigit().textSelection(.enabled)
                    ForEach(rules, id: \.mark) { rule in
                        Button { model.show(rule.mark, entry) } label: { Text(verbatim: "Because \(rule.words)").foregroundStyle(Palette.caption).multilineTextAlignment(.leading) }.buttonStyle(.plain)
                    }
                    if case let .failed(problem) = because.reading { Text(verbatim: problem).foregroundStyle(Palette.out).textSelection(.enabled) }
                }
                if because.steps.isEmpty {
                    Text("This is written in the program as it is.").foregroundStyle(Palette.caption)
                } else {
                    VStack(spacing: 2) { ForEach(because.steps, id: \.self) { step in StepRow(step: step, age: graph.age(step.node, in: frame)) { model.open(step.node, step.path) } } }
                        .padding(.horizontal, -10)
                }
                let knobs = knobs(rules.map(\.mark))
                if !knobs.isEmpty, !model.isLookingBack {
                    VStack(spacing: Scale.gap) { ForEach(knobs) { knob in KnobView(knob: knob) { model.adjust(knob, to: $0) }.id("\(knob.id) \(knob.value)") } }
                        .padding(12)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
                }
            }
            .padding(Scale.block + 8)
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The rules of the program itself. Those inside a library's functions are about how it works.
    private func own(_ because: Because) -> [(mark: CodeMark, words: String)] {
        because.rules.compactMap { rule in
            graph.mark(of: rule.node, isChoice: true).flatMap { $0.place.file == program.name + ".hub" ? ($0, rule.words) : nil }
        }
    }

    /// The levels that are written in the rules that applied.
    private func knobs(_ rules: [CodeMark]) -> [Knob] {
        guard let text = program.program else { return [] }
        let lines = rules.reduce(into: Set<Int>()) { lines, mark in
            if case let .choice(cases) = mark.kind { for one in cases { lines.formUnion(one.start.line ... one.end.line) } }
        }
        return text.knobs.filter { lines.contains($0.line) && ($0.kind == .number || $0.kind == .time) && ["<", ">", "="].contains($0.name.last.map(String.init)) }
    }
}

private struct StepRow: SwiftUI.View {
    let step: Because.Step
    let age: Double?
    let open: () -> Void
    @State private var isOver = false

    var body: some SwiftUI.View {
        Button(action: open) {
            HStack(spacing: Scale.gap) {
                Text(verbatim: step.name.asWords)
                if let entry = step.path.last { Text(verbatim: entry).foregroundStyle(Palette.caption) }
                Spacer(minLength: Scale.block)
                Text(verbatim: age.map { "read \($0.asAge) before" } ?? step.reading.short)
                    .fontWeight(.semibold).foregroundStyle(step.reading.isTrouble ? Palette.out : .primary).monospacedDigit().lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.caption)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(isOver ? 0.06 : 0)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .accessibilityLabel(Text(verbatim: "\(step.name.asWords)\(step.path.last.map { " of \($0)" } ?? ""), \(step.reading.short)"))
    }
}

/// One value that is written in the program, to change on its own.
struct KnobView: SwiftUI.View {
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
            Text(verbatim: knob.name.asWords).lineLimit(1)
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
