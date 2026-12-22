import AppKit
import Foundation
import HubbarSample
import HubbarStage
import SwiftUI
import Testing

/// A UTC timestamp like "2026-12-02T16:00:00Z".
func date(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

/// The size a view wants when offered `size`.
@MainActor
func size(of view: some View, offered size: CGSize) -> CGSize {
    let host = NSHostingView(rootView: view.pinnedToSample())
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    return host.fittingSize
}

/// Draws a view and checks that each of `words` is somewhere in what it says, and gives the drawn
/// view for further checks or presses.
@MainActor @discardableResult
func draw(_ view: some View, _ width: CGFloat, _ height: CGFloat, says words: [String], sourceLocation: SourceLocation = #_sourceLocation) async throws -> Screen {
    let screen = Screen(view, size: CGSize(width: width, height: height))
    var texts: [String] = []
    func missing() -> [String] { words.filter { word in !texts.contains { $0.contains(word) } } }
    // What a view says is there at once, or a moment later when it sets something as it appears.
    try? await eventually("the words show", within: .seconds(2)) {
        texts = screen.texts
        return missing().isEmpty
    }
    for word in missing() {
        Issue.record("it does not say \"\(word)\", only: \(texts.joined(separator: " | "))", sourceLocation: sourceLocation)
    }
    return screen
}
