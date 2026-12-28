import HubbarCore
import SwiftUI

/// What hubbar reads, a tile for each service. What waits for the person stands on top, and a tile opens
/// its fields beside it.
struct ConnectionsView: View {
    let model: ConnectionsModel
    /// The programs that read one of these names.
    let users: ([String]) -> [String]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Scale.block) {
                    if let problem = model.problem { Text(verbatim: problem).foregroundStyle(Palette.out).textSelection(.enabled) }
                    ForEach(model.waiting) { part in WaitingCard(part: part, model: model) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                        ForEach(model.all) { one in ServiceTile(one: one, users: users(one.names), isOpen: model.opened?.id == one.id) { model.show(one.id) } }
                        AddTile { model.add() }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            if model.opened != nil || model.open == .adding(nil) || isAdding {
                Divider()
                ScrollView { side.padding(20).frame(maxWidth: .infinity, alignment: .topLeading) }.frame(width: 380).background(Color.primary.opacity(0.025))
            }
        }
        .task {
            // How long ago something was read goes on while it is looked at.
            while !Task.isCancelled {
                await model.look()
                try? await Task.sleep(for: .seconds(3), tolerance: .seconds(1))
            }
        }
    }

    private var isAdding: Bool { if case .adding = model.open { true } else { false } }

    @ViewBuilder private var side: some View {
        if let one = model.opened {
            VStack(alignment: .leading, spacing: 22) {
                Heading(one.title) { model.close() }
                if !one.names.isEmpty {
                    Text(verbatim: "In a program: " + one.names.map { "source(\"\($0)\")" }.joined(separator: " ")).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.caption).textSelection(.enabled)
                }
                ForEach(Array(one.parts.enumerated()), id: \.element.id) { index, part in
                    if index > 0 { Divider() }
                    PartForm(part: part, hasTitle: one.parts.count > 1, model: model)
                }
                if one.names.contains("budgets") {
                    Divider()
                    BudgetsForm(model: model)
                }
                if let kind = model.kinds.first(where: { $0.id == "machine" && $0.title == one.title }) { Button("Add a machine") { model.add(kind.id) } }
            }
        } else if case let .adding(id) = model.open {
            AddForm(kind: model.kinds.first { $0.id == id }, model: model)
        }
    }
}

private struct Heading: View {
    let title: String
    let close: () -> Void

    init(_ title: String, close: @escaping () -> Void) {
        self.title = title
        self.close = close
    }

    var body: some View {
        HStack {
            Text(verbatim: title).font(Scale.number).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: close) { Image(systemName: "xmark").frame(width: 20, height: 20).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(Palette.caption).help("Close").accessibilityLabel("Close")
        }
    }
}

private struct ServiceTile: View {
    let one: ConnectionShown
    let users: [String]
    let isOpen: Bool
    let open: () -> Void
    @State private var isHovered = false

    private var parts: [ConnectionShown.Part] { one.parts.filter(\.isOn) }
    private var problem: String? { parts.lazy.compactMap(\.problem).first }

    private var says: String {
        if parts.isEmpty { return "Turned off" }
        if one.isWaiting { return "Waits for you" }
        if let problem { return one.parts.count > 1 ? "\(parts.first { $0.problem != nil }?.title ?? ""): \(problem)" : problem }
        let said = parts.compactMap(\.says)
        if !said.isEmpty { return said.joined(separator: ", ") }
        return parts.contains { $0.readAt != nil } ? "Works" : "Not read yet"
    }

    private var color: Color { parts.isEmpty ? Palette.track : one.isWaiting ? Palette.tight : problem != nil ? Palette.out : parts.contains { $0.readAt != nil } ? Palette.used : Palette.track }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(verbatim: one.title).font(Scale.compact).lineLimit(1)
                    Spacer(minLength: 4)
                    Circle().fill(color).frame(width: 9, height: 9).accessibilityHidden(true)
                }
                Spacer(minLength: 8)
                Text(verbatim: says).foregroundStyle(problem != nil && !one.isWaiting ? Palette.out : .primary).lineLimit(2)
                Spacer(minLength: 8)
                Text(verbatim: users.isEmpty ? "Not used by a program" : users.map { $0.asWords.capitalized }.joined(separator: ", ")).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1)
            }
            .tile(fill: isOpen ? Palette.picked : Color.primary.opacity(isHovered ? 0.07 : 0.03), line: isOpen ? .accentColor : Color.primary.opacity(0.13))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: "\(one.title), \(says)")).accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, open)
    }
}

private struct AddTile: View {
    let add: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: add) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Add").font(Scale.compact)
                Spacer(minLength: 8)
                Text("Or ask your agent, for anything else").foregroundStyle(Palette.caption)
                Spacer(minLength: 0)
            }
            .tile(fill: Color.primary.opacity(isHovered ? 0.05 : 0), line: Color.primary.opacity(0.2), dash: [4, 3])
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private extension View {
    func tile(fill: Color, line: Color, dash: [CGFloat] = []) -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading).frame(height: 124)
            .background(RoundedRectangle(cornerRadius: 14).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(line, style: StrokeStyle(lineWidth: 1, dash: dash)))
            .contentShape(.rect(cornerRadius: 14))
    }
}

/// Something only the person can do: fill in what an agent left open, or let a key go to a new address.
private struct WaitingCard: View {
    let part: ConnectionShown.Part
    let model: ConnectionsModel

    private var help: URL? { part.fields.lazy.filter { !$0.isSet }.compactMap(\.help).first }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(part.moves, id: \.self) { move in moved(move) }
            if !part.moves.isEmpty, let trouble = model.troubles[part.id] { Trouble(trouble) }
            if !part.missing.isEmpty {
                HStack(alignment: .top, spacing: 30) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: "\(part.title) needs \(part.missing.count == 1 ? part.missing[0].inSentence : "a few things")").font(Scale.number)
                        if part.fields.contains(where: { $0.input == .secret }) {
                            Text(verbatim: "A key goes into your Keychain, and no agent can read it back.\(part.place.map { " It is only sent to \($0)." } ?? "")").foregroundStyle(Palette.caption).fixedSize(horizontal: false, vertical: true)
                        }
                        if let help { Link(destination: help) { Text(verbatim: "Get it at \(help.host() ?? "its website")") } }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 12) {
                        Fields(fields: part.fields.filter { !$0.isDetail }, id: part.id, model: model, isWide: true)
                        if let trouble = model.troubles[part.id] { Trouble(trouble) }
                        Button("Connect") { Task { await model.save(part.id) } }.buttonStyle(.borderedProminent)
                            .disabled(!model.isComplete(part.fields, of: part.id) || model.busy.contains(part.id))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.tight.opacity(0.7)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("waiting")
    }

    @ViewBuilder private func moved(_ move: ConnectionShown.Move) -> some View {
        Text(verbatim: move.from == nil ? "May \(part.title)'s key be sent?" : "\(part.title) has a new address").font(Scale.number)
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            if let from = move.from { GridRow { Text("Its key was for").foregroundStyle(Palette.caption); Text(verbatim: from).textSelection(.enabled) } }
            GridRow { Text(move.from == nil ? "It would go to" : "It would now go to").foregroundStyle(Palette.caption); Text(verbatim: move.to).fontWeight(.semibold).textSelection(.enabled) }
        }
        Text("If you or your agent didn't change this, don't allow it. Until you do, the key stays here.").foregroundStyle(Palette.caption)
        Button("Send the key there") { Task { await model.allow(part.id, at: move.to) } }.disabled(model.busy.contains(part.id))
    }
}

private struct Trouble: View {
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View { Text(verbatim: words).foregroundStyle(Palette.out).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
}

/// One part of a connection, with its fields to change.
private struct PartForm: View {
    let part: ConnectionShown.Part
    let hasTitle: Bool
    let model: ConnectionsModel
    @State private var isRemoving = false

    private var state: String {
        if !part.isOn { return "Turned off" }
        if part.isWaiting { return "Waits for you" }
        return part.readAt.map { "Read \(ageWords(since: $0, now: .now))" } ?? "Not read yet"
    }

    var body: some View {
        let isChanged = !model.draft(part.id).isEmpty, isBusy = model.busy.contains(part.id)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                if hasTitle { Text(verbatim: part.title).font(Scale.compact) }
                Text(verbatim: state).font(Scale.small).foregroundStyle(Palette.caption)
                if let place = part.place { Text(verbatim: place).font(Scale.small).foregroundStyle(Palette.caption).textSelection(.enabled) }
                if part.isOn, let problem = part.problem { Trouble(problem).padding(.top, 4) }
            }
            Fields(fields: part.fields.filter { !$0.isDetail }, id: part.id, model: model)
            let details = part.fields.filter(\.isDetail)
            if !details.isEmpty { DisclosureGroup("More") { Fields(fields: details, id: part.id, model: model).padding(.top, 10) } }
            if let trouble = model.troubles[part.id] { Trouble(trouble) }
            HStack {
                if isChanged {
                    Button("Save") { Task { await model.save(part.id) } }.buttonStyle(.borderedProminent).disabled(isBusy || !model.isComplete(part.fields, of: part.id))
                    Button("Cancel") { model.drop(part.id) }
                } else {
                    if part.isOn, !part.isWaiting, !part.id.hasPrefix("action:") { Button("Read now") { Task { await model.read(part.id) } }.disabled(isBusy) }
                    if part.canTurnOff { Button(part.isOn ? "Turn off" : "Turn on") { Task { await model.turn(part.id, on: !part.isOn) } }.disabled(isBusy) }
                    Spacer()
                    if part.canRemove { Button("Remove") { isRemoving = true }.buttonStyle(.plain).foregroundStyle(Palette.out).disabled(isBusy) }
                }
            }
        }
        .confirmationDialog(Text(verbatim: "Remove \(part.title)?"), isPresented: $isRemoving) {
            Button("Remove", role: .destructive) { Task { await model.remove(part.id) } }
        } message: { Text("Programs that read it will miss it. Its keys leave your Keychain too, and can't be brought back.") }
    }
}

private struct AddForm: View {
    let kind: ConnectionKind?
    let model: ConnectionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Heading(kind.map { "Add \($0.title)" } ?? "Add") { model.close() }
            if let kind {
                Fields(fields: kind.fields.filter { !$0.isDetail }, id: kind.id, model: model)
                if let trouble = model.troubles[kind.id] { Trouble(trouble) }
                Button("Add") { Task { await model.add(kind) } }.buttonStyle(.borderedProminent).disabled(!model.isComplete(kind.fields, of: kind.id) || model.busy.contains(kind.id))
            } else {
                ForEach(model.kinds) { kind in Button { model.add(kind.id) } label: { Text(verbatim: kind.title).frame(maxWidth: .infinity, alignment: .leading) }.controlSize(.large) }
                Text("For anything else, ask your agent. It can write a connection with its own fields, and you only fill in what it can't know.").foregroundStyle(Palette.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct Fields: View {
    let fields: [ConnectionShown.Field]
    let id: String
    let model: ConnectionsModel
    var isWide = false

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading), count: isWide && fields.count > 2 ? 2 : 1), alignment: .leading, spacing: 12) {
            ForEach(fields) { field in
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: field.label).font(Scale.small).foregroundStyle(Palette.caption).accessibilityHidden(true)
                    input(field)
                }
            }
        }
    }

    @ViewBuilder private func input(_ field: ConnectionShown.Field) -> some View {
        let text = Binding { model.text(field, of: id) } set: { model.type($0, field, of: id) }
        switch field.input {
        case .text: TextField("", text: text).textFieldStyle(.roundedBorder).accessibilityLabel(Text(verbatim: field.label))
        case .choice:
            Picker("", selection: text) {
                if text.wrappedValue.isEmpty { Text("Choose").tag("") }
                ForEach(field.choices, id: \.value) { Text(verbatim: $0.label).tag($0.value) }
            }
            .labelsHidden().accessibilityLabel(Text(verbatim: field.label))
        case .secret:
            if field.isSet, !model.isReplacing(field, of: id) {
                HStack {
                    Text("In your Keychain").foregroundStyle(Palette.caption).accessibilityLabel(Text(verbatim: "\(field.label), in your Keychain"))
                    Spacer()
                    Button("Replace") { model.type("", field, of: id) }.accessibilityLabel(Text(verbatim: "Replace \(field.label)"))
                }
            } else { SecureField("", text: text).textFieldStyle(.roundedBorder).accessibilityLabel(Text(verbatim: field.label)) }
        }
    }
}

private extension String {
    /// "API key" stays, "Management key" becomes "a management key".
    var inSentence: String {
        let isWord = dropFirst().first?.isLowercase == true, words = isWord ? prefix(1).lowercased() + dropFirst() : self
        return ("aeiou".contains(words.lowercased().prefix(1)) ? "an " : "a ") + words
    }
}
