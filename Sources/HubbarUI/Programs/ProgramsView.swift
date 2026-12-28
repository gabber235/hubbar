import HubbarProgram
import SwiftUI

/// The window to look into programs. What a program shows is on the left as it is in the menu bar;
/// a click on any part of it tells why it says that, and leads from there down through the code.
public struct ProgramsView: SwiftUI.View {
    @Bindable private var model: ProgramsModel
    @State private var showsKeys = false

    public init(_ model: ProgramsModel) { self.model = model }

    public var body: some SwiftUI.View {
        VStack(spacing: 0) {
            tabs
            Divider()
            if model.isConnecting, let connections = model.connections { ConnectionsView(model: connections, users: model.users) } else if let program = model.shown {
                if program.graph == nil { Broken(program: program) } else {
                    HStack(spacing: 0) {
                        Surfaces(program: program, model: model).frame(width: 510)
                        Divider()
                        VStack(spacing: 0) {
                            Trail(model: model)
                            Divider()
                            inside(program)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    Divider()
                    TimeStrip(model: model)
                }
            } else { empty }
        }
        .font(Scale.body)
        .frame(minWidth: 1000, minHeight: 540)
        .background(Color(nsColor: .windowBackgroundColor))
        .onExitCommand { if model.isConnecting { model.connections?.close() } else { model.back() } }
    }

    private var tabs: some SwiftUI.View {
        HStack(spacing: Scale.line) {
            ForEach(model.programs) { program in
                tab(program.name.asWords.capitalized, spoken: program.name + (program.problem == nil ? "" : ", has a problem"), isChosen: !model.isConnecting && program.name == model.program?.name) {
                    if program.problem != nil { Circle().fill(Palette.out).frame(width: 6, height: 6) }
                } open: { model.chosen = program.name }
            }
            if let connections = model.connections {
                let waiting = connections.waiting.count
                tab("Connections", spoken: "Connections" + (waiting == 0 ? "" : ", \(waiting) waiting for you"), isChosen: model.isConnecting) {
                    if waiting > 0 { Text(verbatim: "\(waiting)").font(.system(size: 10, weight: .bold)).foregroundStyle(.black).padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(Palette.tight)) }
                } open: { model.isConnecting = true }
            }
            Spacer(minLength: 0)
            if !model.isConnecting, let problem = model.problem ?? model.shown?.problem, model.shown?.graph != nil {
                Text(verbatim: problem).font(Scale.small).foregroundStyle(Palette.out).lineLimit(2).help(problem).textSelection(.enabled)
            }
            if model.adjusted > 0, !model.isConnecting { Button("Undo last") { model.undo() }.controlSize(.small) }
            if let shortcuts = model.shortcuts {
                Button { showsKeys.toggle() } label: { Image(systemName: "keyboard").contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(Palette.caption)
                    .help("Keys that work in any app").accessibilityLabel("Keys that work in any app")
                    .popover(isPresented: $showsKeys, arrowEdge: .bottom) { AnywhereShortcutRows(shortcuts: shortcuts) }
            }
        }
        .padding(.horizontal, Scale.block).padding(.vertical, Scale.gap)
    }

    private func tab(_ title: String, spoken: String, isChosen: Bool, @ViewBuilder mark: () -> some SwiftUI.View, open: @escaping () -> Void) -> some SwiftUI.View {
        Button(action: open) {
            HStack(spacing: 6) {
                Text(verbatim: title).fontWeight(isChosen ? .semibold : .regular)
                mark()
            }
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(isChosen ? 0.1 : 0)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    @ViewBuilder private func inside(_ program: ProgramShown) -> some SwiftUI.View {
        if let graph = program.graph, let frame = program.frame, let stop = model.trail.last {
            if case .part = stop.origin {
                if let value = model.value(at: stop) { WhyView(node: value.node, entry: value.entry, graph: graph, frame: frame, program: program, model: model) } else { hint("This isn't shown at the moment.") }
            } else if let text = program.program {
                CodeView(program: text, graph: graph, frame: frame, stop: stop, model: model)
            }
        } else {
            hint(program.frame == nil ? "This program has not run yet." : "Click anything in the menu to see why it says that.")
        }
    }

    private func hint(_ words: LocalizedStringKey) -> some SwiftUI.View {
        Text(words).foregroundStyle(Palette.caption).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some SwiftUI.View {
        VStack(spacing: Scale.gap) {
            Text("No programs yet").font(Scale.number)
            Text(verbatim: "Ask your agent for one, or start with: hubbarctl example machines").foregroundStyle(Palette.caption).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Broken: SwiftUI.View {
    let program: ProgramShown

    var body: some SwiftUI.View {
        VStack(spacing: Scale.gap) {
            Text("This program doesn't run").font(Scale.number)
            Text(verbatim: program.problem ?? "It was not started yet.").foregroundStyle(Palette.caption).multilineTextAlignment(.center).textSelection(.enabled)
        }
        .padding(Scale.block).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Everything the program shows, to click on.
private struct Surfaces: SwiftUI.View {
    let program: ProgramShown
    let model: ProgramsModel

    var body: some SwiftUI.View {
        // A menu keeps the width it has under the menu bar, which can be more than there is here.
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: Scale.gap + 4) {
                if let graph = program.graph, let frame = program.frame {
                    ForEach(graph.items, id: \.self) { item in
                        if let bar = frame[Surface.bar + item], !bar.isHidden {
                            surface(bar, Surface.bar + item, in: .bar).padding(.horizontal, 12).frame(height: 28).background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                        if let menu = frame[Surface.menu + item], !menu.isHidden {
                            plate(surface(menu, Surface.menu + item, in: .menu))
                            if let beside = beside(menu, Surface.menu + item) { beside }
                        }
                    }
                }
            }
            .padding(Scale.block)
            .fixedSize(horizontal: true, vertical: false)
        }
        .defaultScrollAnchor(.topLeading)
        .background(Color.primary.opacity(0.025))
    }

    private func plate(_ view: some SwiftUI.View) -> some SwiftUI.View {
        view.padding(Scale.block - 4).frame(minWidth: 300, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12)))
    }

    /// The part of this surface the trail starts at.
    private func picked(_ surface: String) -> [Int]? {
        if case .part(surface, let part)? = model.trail.first?.origin { part } else { nil }
    }

    private func surface(_ view: HubbarProgram.View, _ name: String, in place: SurfaceView.Place, under root: [Int] = []) -> some SwiftUI.View {
        let part = picked(name)
        return SurfaceView(view, in: place) { model.press($0) }
            .environment(\.picking, Picking(picked: part.flatMap { $0.starts(with: root) ? Array($0.dropFirst(root.count)) : nil }) { model.pick(name, root + $0) })
    }

    /// What opens beside the picked part when the pointer rests on it in the menu.
    private func beside(_ menu: HubbarProgram.View, _ name: String) -> AnyView? {
        var view = menu, found: (detail: HubbarProgram.View, root: [Int])?, at: [Int] = []
        for index in picked(name) ?? [] {
            if case let .hover(_, detail) = view { found = (detail, at + [1]) }
            guard view.inside.indices.contains(index) else { break }
            view = view.inside[index]
            at.append(index)
        }
        guard let found, !found.detail.isHidden else { return nil }
        return AnyView(VStack(alignment: .leading, spacing: 6) {
            Text("Opens beside it").font(Scale.small).foregroundStyle(Palette.caption)
            plate(surface(found.detail, name, in: .menu, under: found.root))
        })
    }
}

/// The way from the menu to what is shown now. Every step on it leads back.
private struct Trail: SwiftUI.View {
    let model: ProgramsModel

    var body: some SwiftUI.View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(model.trail.enumerated()), id: \.offset) { index, stop in
                        if index > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.caption).accessibilityHidden(true) }
                        let isLast = index == model.trail.count - 1
                        Button { model.back(to: index) } label: {
                            Text(verbatim: stop.title.asWords).fontWeight(isLast ? .semibold : .regular).foregroundStyle(isLast ? Color.primary : Palette.caption).lineLimit(1).fixedSize()
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(isLast ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.never).defaultScrollAnchor(.trailing)
            if !model.isReading { Button("Read the program") { model.read() }.controlSize(.small) }
        }
        .padding(.horizontal, Scale.block).frame(height: 40)
    }
}
