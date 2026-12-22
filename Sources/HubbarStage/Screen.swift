import AppKit
import HubbarSample
import HubbarUI
import SwiftUI

/// A view laid out for real in a quiet window, with its elements to read and press. The window
/// need not be on screen: a test never shows it.
@MainActor
public final class Screen {
    public let window: QuietWindow
    public let size: CGSize
    private let host: NSView

    /// Without `animated`, every change is drawn at once. An element reports the place it ends up
    /// while its animation still runs, so a real click aimed at it could land on what is passing.
    public init(_ view: some View, size: CGSize, dark: Bool = false, animated: Bool = false, window make: @MainActor (NSView) -> QuietWindow = QuietWindow.init(content:)) {
        // SwiftUI makes its accessibility elements only once VoiceOver or the like runs. This tells
        // it so, for this process alone, the way VoiceOver does. The method is deprecated for
        // describing one's own views, with no other way to say this, so it is called by name.
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
        let host = FirstClickHost(rootView: view
            .transaction {
                guard !animated else { return }
                $0.animation = nil
                $0.disablesAnimations = true
            }
            .pinnedToSample()
            .frame(width: size.width, height: size.height))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = CGRect(origin: .zero, size: size)
        self.host = host
        self.size = size
        window = make(host)
        host.layoutSubtreeIfNeeded()
    }

    /// What the view looks like now, as a PNG at twice its size.
    public func picture() throws -> Data { try host.picture() }

    public var root: Element { Element(host, in: window) }

    public func find(_ query: Query) -> Element? { root.first(query) }
    public func shows(_ query: Query) -> Bool { find(query) != nil }

    /// Everything the view says, in reading order.
    public var texts: [String] { root.all.map(\.words).filter { !$0.isEmpty } }

    /// Waits until `query` finds an element and gives it.
    public func element(_ query: Query, inside container: Query? = nil) async throws -> Element {
        var found: Element?
        try await eventually("\(query)\(container.map { " in \($0)" } ?? "") shows") {
            found = container.map { self.find($0)?.first(query) } ?? self.find(query)
            return found != nil
        }
        return found!
    }

    /// Presses an element once it shows, and waits for what that changes to be drawn.
    public func press(_ query: Query, inside container: Query? = nil) async throws {
        let element = try await element(query, inside: container)
        guard element.press() else { throw StageError("\(query) can't be pressed") }
        try await settle()
    }

    /// Waits until the view stops changing: what it says and where things are stay the same for a
    /// few looks in a row. For checks that something did not happen, and before aiming at a spot.
    public func settle() async throws {
        var last: [String] = []
        var moved: [String] = []
        var same = 0
        do {
            try await eventually("the view comes to rest") {
                let now = self.root.all.map { "\($0.words) \($0.frame)" }
                same = now == last && !self.host.holdsMovingView ? same + 1 : 0
                if same == 0 { moved = Array(Set(now).symmetricDifference(last)).sorted() }
                last = now
                return same >= 3
            }
        } catch let error as StageError {
            throw StageError("\(error); still changing: \(moved.prefix(6).joined(separator: ", "))")
        }
    }
}

/// Waits for `condition`, looking often, and fails with what it waited for when `limit` passes. On
/// a busy Mac with many tests sharing the main thread that can come after a look or two, so it
/// looks a good number of times before it gives up.
@MainActor
public func eventually(_ what: String, within limit: Duration = .seconds(10), _ condition: () throws -> Bool) async throws {
    let end = ContinuousClock.now + limit
    var looks = 0
    while try !condition() {
        looks += 1
        guard ContinuousClock.now < end || looks < 50 else { throw StageError("waited \(limit) and it never happened: \(what)") }
        try await Task.sleep(for: .milliseconds(15))
    }
}

public struct StageError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Takes the first click even while this tool is not the active app, so a play never has to take
/// focus away from whatever the person is doing.
private final class FirstClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private extension NSView {
    /// Whether the canvas inside, if there is one, is still on its way.
    var holdsMovingView: Bool { (self as? any MovingView)?.isMoving == true || subviews.contains(where: \.holdsMovingView) }
}

public extension NSView {
    /// Draws the view, at rest, into a PNG at twice its size.
    func picture() throws -> Data {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { throw CocoaError(.fileWriteUnknown) }
        bitmap.size = bounds.size
        cacheDisplay(in: bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return png
    }
}
