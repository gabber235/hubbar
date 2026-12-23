import AppKit
import SwiftUI

/// The shortcuts that work while another app is in front. Each is off until the person picks its
/// keys, since any keys hubbar would take by itself could be ones another app uses.
@MainActor @Observable
public final class AnywhereShortcuts {
    public enum Action: String, CaseIterable, Identifiable, Sendable {
        case menu, studio, refresh

        public var id: String { rawValue }

        var words: String {
            switch self {
            case .menu: "Open the menu"
            case .studio: "Open the studio"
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
    @ObservationIgnored private let save: ([Action: Keys]) -> Void

    public init(saved: [Action: Keys] = [:], take: @escaping (Action, Keys?) -> Bool, save: @escaping ([Action: Keys]) -> Void) {
        (self.take, self.save) = (take, save)
        keys = saved.filter { take($0.key, $0.value) }
    }

    func pick(_ action: Action) {
        (picking, problem) = (action, nil)
        KeyboardReach.shared.recorder = { [weak self] in self?.pressed($0) }
    }

    func stopPicking() {
        picking = nil
        KeyboardReach.shared.recorder = nil
    }

    func clear(_ action: Action) {
        _ = take(action, nil)
        keys[action] = nil
        problem = nil
        save(keys)
    }

    private func pressed(_ event: NSEvent) {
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

extension EnvironmentValues {
    /// Set by the app; a still or a test of the studio alone has none.
    @Entry public var shortcutsFromAnywhere: AnywhereShortcuts?
}

/// The shortcuts from anywhere in the overview, each with a button to pick its keys.
struct AnywhereShortcutRows: View {
    let shortcuts: AnywhereShortcuts

    var body: some View {
        ForEach(AnywhereShortcuts.Action.allCases) { action in
            HStack(spacing: 4) {
                Text(action.words).font(Scale.body)
                Spacer(minLength: 10)
                if shortcuts.picking == action {
                    Text("Press the keys").font(Scale.small.weight(.medium)).foregroundStyle(Color.accentColor)
                    IconButton("xmark", "Stop", size: 20) { shortcuts.stopPicking() }
                } else if let keys = shortcuts.keys[action] {
                    Button { shortcuts.pick(action) } label: { KeyCap(keys.mark) }.buttonStyle(.bare).help("Pick other keys")
                    IconButton("xmark", "Turn off", size: 20) { shortcuts.clear(action) }
                } else {
                    Button { shortcuts.pick(action) } label: { KeyCap("Pick keys") }.buttonStyle(.bare).help("Pick keys that work in any app")
                        .accessibilityIdentifier("pick:\(action.rawValue)")
                }
            }
            .frame(minHeight: 20)
        }
        if let problem = shortcuts.problem {
            Text(problem).font(Scale.small).foregroundStyle(Palette.out)
        }
        Color.clear.frame(height: 0).onDisappear { shortcuts.stopPicking() }
    }
}
