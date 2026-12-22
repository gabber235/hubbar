import Carbon.HIToolbox
import Foundation
import HubbarUI

/// Takes keys from macOS for use in any app. Carbon's hot keys are the one way that asks the person
/// for no permission: the app never sees any other key.
@MainActor
final class HotKeys {
    private var taken: [AnywhereShortcuts.Action: EventHotKeyRef] = [:]
    private let run: (AnywhereShortcuts.Action) -> Void
    private static let signature: OSType = 0x4855_4252 // "HUBR"

    init(run: @escaping (AnywhereShortcuts.Action) -> Void) {
        self.run = run
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            var id = EventHotKeyID()
            let read = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard read == noErr, id.signature == HotKeys.signature, let context else { return OSStatus(eventNotHandledErr) }
            let index = Int(id.id)
            // Carbon calls on the main thread. The app keeps this object for as long as it runs.
            nonisolated(unsafe) let raw = context
            MainActor.assumeIsolated {
                Unmanaged<HotKeys>.fromOpaque(raw).takeUnretainedValue().run(AnywhereShortcuts.Action.allCases[index])
            }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// Takes `keys` for `action` in place of those it had, or only lets those go. False when they
    /// can't be had.
    func take(_ action: AnywhereShortcuts.Action, _ keys: AnywhereShortcuts.Keys?) -> Bool {
        if let old = taken.removeValue(forKey: action) { UnregisterEventHotKey(old) }
        guard let keys, let index = AnywhereShortcuts.Action.allCases.firstIndex(of: action) else { return true }
        var held = 0
        if keys.held.contains(.command) { held |= cmdKey }
        if keys.held.contains(.option) { held |= optionKey }
        if keys.held.contains(.control) { held |= controlKey }
        if keys.held.contains(.shift) { held |= shiftKey }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: UInt32(index))
        guard RegisterEventHotKey(UInt32(keys.code), UInt32(held), id, GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &ref) == noErr, let ref else { return false }
        taken[action] = ref
        return true
    }
}

extension AnywhereShortcuts {
    private static let key = "shortcutsFromAnywhere"

    /// The picked keys, as this Mac's settings keep them.
    convenience init(_ hotKeys: HotKeys) {
        let data = UserDefaults.standard.data(forKey: Self.key)
        let saved = data.flatMap { try? JSONDecoder().decode([String: Keys].self, from: $0) } ?? [:]
        self.init(
            saved: Dictionary(uniqueKeysWithValues: saved.compactMap { name, keys in Action(rawValue: name).map { ($0, keys) } }),
            take: hotKeys.take,
            save: { keys in
                let named = Dictionary(uniqueKeysWithValues: keys.map { ($0.key.rawValue, $0.value) })
                UserDefaults.standard.set(try? JSONEncoder().encode(named), forKey: Self.key)
            }
        )
    }
}
