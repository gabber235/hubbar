import AppKit
import HubbarStage
@testable import HubbarUI
import SwiftUI

// Temporary: on macOS 26 a click on the dock's Add does nothing and one on a budget's note misses its
// editor, both only there. This clicks each way of building the two, so one CI run names the part
// that takes the click. It prints and never fails. Goes with the fix.

@Observable private final class Taps { var count = 0 }

private struct NoteProbe: View {
    var hint = false, secondFocus = false, stroke = true, hintBehind = false
    @State private var note = ""
    @FocusState private var field: Int?
    @FocusState private var ring: Bool

    var body: some View {
        let base = Text(note + "\n").frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading).hidden()
            .overlay {
                TextEditor(text: $note).scrollContentBackground(.hidden).scrollDisabled(true).focused($field, equals: 1)
                    .background(alignment: .topLeading) { if hintBehind { Text("What it is for") } }
            }
            .overlay(alignment: .topLeading) { if hint { Text("What it is for").allowsHitTesting(false) } }
        Group {
            if secondFocus { base.focused($ring) } else { base }
        }
        .padding(8)
        .overlay { if stroke { Corner.shape(7).strokeBorder(Color.gray) } }
        .frame(width: 300)
    }
}

/// The note as the budget card builds it, with the studio's own field face.
private struct FaceProbe: View {
    @State private var note = ""
    @FocusState private var field: Int?

    var body: some View {
        Text(note + "\n").frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading).hidden()
            .overlay { TextEditor(text: $note).scrollContentBackground(.hidden).scrollDisabled(true).focused($field, equals: 1) }
            .fieldFace()
            .frame(width: 300)
    }
}

private struct BarProbe: View {
    enum Fold { case none, same, menu }
    let taps: Taps
    var fold = Fold.none
    var studioStyle = true, panel = false, lineOver = false, overNative = false

    var body: some View {
        ZStack(alignment: .bottom) {
            if overNative { Native() }
            if fold == .none { bar(menu: false) } else {
                ViewThatFits(in: .horizontal) {
                    bar(menu: false)
                    bar(menu: fold == .menu)
                }
            }
        }
        .frame(width: 460, height: 200)
    }

    @ViewBuilder private func bar(menu: Bool) -> some View {
        let row = HStack {
            let button = Button { taps.count += 1 } label: { Label("Add", systemImage: "plus").contentShape(Rectangle()) }
            if studioStyle { button.buttonStyle(.studio(.primary)) } else { button.buttonStyle(.plain) }
            if menu {
                Menu { Button("One") {} } label: { Text("Views") }.menuStyle(.button).buttonStyle(.studio(.quiet)).fixedSize()
            } else { Text("Views") }
        }
        if panel {
            row.padding(6).fixedSize().studioPanel()
                // The panel as it was: its line over the content.
                .overlay { if lineOver { Corner.shape(Corner.card).strokeBorder(Ground.edge) } }
                .findable("dock")
        } else { row }
    }

    private struct Native: NSViewRepresentable {
        func makeNSView(context _: Context) -> NSView { NSView() }
        func updateNSView(_: NSView, context _: Context) {}
    }
}

private func press(_ query: Query, in screen: Screen) async throws -> String {
    try await screen.settle()
    let frame = try await screen.element(query).frame
    let spot = CGPoint(x: frame.midX, y: frame.midY)
    let hit = PlayTrace.under(spot, in: screen.window)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        NSApplication.shared.postEvent(NSEvent.mouseEvent(
            with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: screen.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
        )!, atStart: false)
        try await Task.sleep(for: .milliseconds(60))
    }
    try await Task.sleep(for: .milliseconds(500))
    try await screen.settle()
    return "over \(hit)"
}

private func onScreen(_ view: some View) -> Screen {
    let screen = Screen(view, size: CGSize(width: 500, height: 300), dark: true, animated: true, window: PlayWindow.init(content:))
    screen.window.showBehindEverything()
    return screen
}

func probeHits() async {
    print("PROBE macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
    func attempt(_ name: String, _ body: () async throws -> String) async {
        do { print("PROBE \(name): \(try await body())") } catch { print("PROBE \(name): \(error)") }
        PlayWatchdog.mark("probe \(name)")
    }
    let notes: [(String, AnyView)] = [
        ("as main had it", AnyView(NoteProbe())),
        ("with the hint over it", AnyView(NoteProbe(hint: true))),
        ("with the second focus", AnyView(NoteProbe(secondFocus: true))),
        ("with both", AnyView(NoteProbe(hint: true, secondFocus: true))),
        ("with the hint behind it", AnyView(NoteProbe(hintBehind: true))),
        ("with both, no line", AnyView(NoteProbe(hint: true, secondFocus: true, stroke: false))),
        ("with fieldFace, no hint", AnyView(FaceProbe())),
        ("as main had it, scaled", AnyView(NoteProbe().readable(at: 0.77))),
        ("with the hint behind it, scaled", AnyView(NoteProbe(hintBehind: true).readable(at: 0.77))),
    ]
    for (name, view) in notes {
        await attempt("note \(name)") {
            let screen = onScreen(view.accessibilityElement(children: .contain).accessibilityIdentifier("note"))
            defer { screen.window.orderOut(nil) }
            let hit = try await press("note", in: screen)
            return "\(screen.window.firstResponder is NSText ? "TYPES" : "LOST"), \(hit)"
        }
    }
    for fold in [BarProbe.Fold.none, .same, .menu] {
        for (studioStyle, panel, lineOver, overNative) in [
            (false, false, false, false), (true, false, false, false), (true, true, false, false), (true, true, true, false), (true, true, true, true),
        ] {
            await attempt("bar fold=\(fold) studioStyle=\(studioStyle) panel=\(panel) lineOver=\(lineOver) overNative=\(overNative)") {
                let taps = Taps()
                let screen = onScreen(BarProbe(taps: taps, fold: fold, studioStyle: studioStyle, panel: panel, lineOver: lineOver, overNative: overNative))
                defer { screen.window.orderOut(nil) }
                let hit = try await press(.words("Add"), in: screen)
                return "\(taps.count == 1 ? "WORKS" : "LOST"), \(hit)"
            }
        }
    }
    let real: [(String, @MainActor (StudioStage, Screen) -> Bool)] = [
        ("Add", { $1.shows("add-menu") }), ("Find", { $1.shows("find") }), ("Save view", { stage, _ in stage.layout.canvas.views.count == 1 }),
    ]
    for (name, worked) in real {
        await attempt("real dock \(name)") {
            let stage = StudioStage()
            let screen = stage.screen(animated: true, window: PlayWindow.init(content:))
            screen.window.showBehindEverything()
            defer { screen.window.orderOut(nil) }
            let hit = try await press(.words(name), in: screen)
            return "\(worked(stage, screen) ? "WORKS" : "LOST"), \(hit)"
        }
    }
}
