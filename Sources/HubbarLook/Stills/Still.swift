import AppKit
import HubbarUI
import HubbarSample
import HubbarStage
import SwiftUI

/// One picture of a view, drawn offscreen in light and dark. The view sets its own size.
struct Still {
    let name: String
    /// Whether it is drawn as the Increase Contrast setting asks.
    let contrast: Bool
    let view: @MainActor () -> AnyView

    init(_ name: String, contrast: Bool = false, _ view: @escaping @MainActor () -> any View) {
        self.name = name
        self.contrast = contrast
        self.view = { AnyView(view()) }
    }
}

/// Every still. To add one, add a line to the list it belongs to.
let stills: [Still] = menuBarStills + menuStills + itemStills + severalStills + stateStills + hoverStills + limitStills + connectionStills + inspectorStills + studioStills + programStills

/// Draws the named stills, or all of them, into `light` and `dark` folders.
func drawStills(_ names: [String], into folder: URL) throws {
    let unknown = names.filter { name in !stills.contains { $0.name == name } }
    guard unknown.isEmpty else { throw UnknownName(unknown, of: "still", known: stills.map(\.name)) }
    for still in stills where names.isEmpty || names.contains(still.name) {
        for (theme, dark) in [("light", false), ("dark", true)] {
            let file = folder.appending(path: "\(theme)/\(still.name).png")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Contrast.$forced.withValue(still.contrast) { try draw(still.view(), dark: dark, contrast: still.contrast) }.write(to: file)
            if !names.isEmpty { print(file.path(percentEncoded: false)) }
        }
    }
}

private func draw(_ view: AnyView, dark: Bool, contrast: Bool) throws -> Data {
    let host = NSHostingView(rootView: view
        // A still shows where things end up, never a frame partway through an animation.
        .transaction { $0.disablesAnimations = true }
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\._colorSchemeContrast, contrast ? .increased : .standard)
        .pinnedToSample()
        .background(Color(nsColor: .windowBackgroundColor)))
    host.appearance = NSAppearance(named: contrast ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua) : (dark ? .darkAqua : .aqua))
    host.frame = CGRect(origin: .zero, size: host.fittingSize)
    host.layoutSubtreeIfNeeded()
    return try host.picture()
}
