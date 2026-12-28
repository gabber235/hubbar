import AppKit
import SwiftUI

/// The shortcuts that work while another app is in front. Each is off until the person picks its
/// keys, since any keys hubbar would take by itself could be ones another app uses.
@MainActor @Observable
public final class AnywhereShortcuts {
    public enum Action: String, CaseIterable, Identifiable, Sendable {
        // The window's name is as it was saved while that was still the studio's.
        case menu, window = "studio", refresh

        public var id: String { rawValue }

        var words: String {
            switch self {
            case .menu: "Open the menu"
            case .window: "Open hubbar's window"
            case .refresh: "Refresh"
            }
        }
    }

    /// Keys by where they are on the keyboard, which is how macOS takes them from anywhere.
    public struct Keys: Codable, Equatable, Sendable {
        public let code: UInt16
        let holds: Int
        /// As they read on the keyboard they were picked on.
        let mark: String

        public var held: KeyChord.Held { KeyChord.Held(rawValue: holds) }

        /// The keys of a press, or nil when they would get in the way of typing.
        init?(_ event: NSEvent) {
            let held = KeyChord.Held(event.modifierFlags)
            guard !held.isDisjoint(with: [.command, .control, .option]) else { return nil }
            let named: [KeyChord.Key] = [.up, .down, .left, .right, .enter, .escape, .delete, .tab]
            let key = named.first { $0.codes.contains(event.keyCode) }?.mark
                ?? (event.keyCode == 49 ? "Space" : event.charactersIgnoringModifiers?.uppercased() ?? "")
            guard !key.isEmpty else { return nil }
            (code, holds, mark) = (event.keyCode, held.rawValue, held.marks + key)
        }
    }

    public private(set) var keys: [Action: Keys]
    /// The one whose keys are being picked now.
    private(set) var picking: Action?
    private(set) var problem: String?

    /// Takes keys for an action, or lets them go. False when macOS or another app has them.
    @ObservationIgnored private let take: (Action, Keys?) -> Bool
    /// Has every key while keys are being picked.
    @ObservationIgnored private var recorder: Any?
    @ObservationIgnored private let save: ([Action: Keys]) -> Void

    public init(saved: [Action: Keys] = [:], take: @escaping (Action, Keys?) -> Bool, save: @escaping ([Action: Keys]) -> Void) {
        (self.take, self.save) = (take, save)
        keys = saved.filter { take($0.key, $0.value) }
    }

    func pick(_ action: Action) {
        (picking, problem) = (action, nil)
        guard recorder == nil else { return }
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            pressed(event)
            return nil
        }
    }

    func stopPicking() {
        picking = nil
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
    }

    func clear(_ action: Action) {
        _ = take(action, nil)
        keys[action] = nil
        problem = nil
        save(keys)
    }

    func pressed(_ event: NSEvent) {
        guard let action = picking else { return }
        let bare = KeyChord.Held(event.modifierFlags).isEmpty
        if bare, KeyChord.Key.escape.codes.contains(event.keyCode) { return stopPicking() }
        guard let new = Keys(event) else { return problem = "Hold ⌘, ⌃ or ⌥ with it." }
        if let other = keys.first(where: { $0.value.code == new.code && $0.value.holds == new.holds && $0.key != action })?.key {
            return problem = "\(new.mark) is taken: \(other.words)."
        }
        guard take(action, new) else {
            // The keys it had still work.
            if let old = keys[action] { _ = take(action, old) }
            return problem = "\(new.mark) is taken by another app."
        }
        keys[action] = new
        problem = nil
        save(keys)
        stopPicking()
    }
}

/// The keys that work in any app, each with a button to pick them.
struct AnywhereShortcutRows: View {
    let shortcuts: AnywhereShortcuts

    var body: some View {
        VStack(alignment: .leading, spacing: Scale.gap) {
            Text("Keys that work in any app").font(Scale.body.weight(.semibold))
            ForEach(AnywhereShortcuts.Action.allCases) { action in
                HStack(spacing: Scale.gap) {
                    Text(verbatim: action.words)
                    Spacer(minLength: Scale.block)
                    if shortcuts.picking == action {
                        Text("Press the keys").foregroundStyle(Color.accentColor)
                        Button("Stop") { shortcuts.stopPicking() }
                    } else {
                        Button { shortcuts.pick(action) } label: { Text(verbatim: shortcuts.keys[action]?.mark ?? "Pick keys") }
                            .accessibilityLabel(Text(verbatim: "\(action.words): \(shortcuts.keys[action]?.mark ?? "pick keys")"))
                        if shortcuts.keys[action] != nil { Button("Turn off") { shortcuts.clear(action) } }
                    }
                }
            }
            if let problem = shortcuts.problem { Text(verbatim: problem).font(Scale.small).foregroundStyle(Palette.out) }
        }
        .controlSize(.small)
        .padding(Scale.block)
        .frame(width: 340)
        .onDisappear { shortcuts.stopPicking() }
    }
}
