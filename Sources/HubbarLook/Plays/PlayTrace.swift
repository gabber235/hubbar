import AppKit
import HubbarStage

/// What the play did last and what the window made of it: which events reached it and when, where
/// each target was, and every change of who has the keyboard. Printed only when a check fails, so a
/// failure on a machine nobody can look at (CI) says what happened. Holds no typed text.
final class PlayTrace {
    private static let kept = 60
    private let began = ProcessInfo.processInfo.systemUptime
    private var lines: [String] = []
    /// How much of `lines` an earlier failure of this play already printed.
    private var printed = 0
    /// Where the play last aimed.
    var spot: CGPoint?

    func note(_ line: String) {
        lines.append(String(format: "%8.3f  ", ProcessInfo.processInfo.systemUptime - began) + line)
        guard lines.count > Self.kept else { return }
        lines.removeFirst()
        printed = max(0, printed - 1)
    }

    /// Prints what came since the last failure, and what the window holds now.
    func print(_ window: NSWindow, _ root: Element) {
        let all = root.all
        var now = ["keyboard: \(Self.name(window.firstResponder))"]
        if let spot {
            now.append("under \(Self.text(spot)): \(Self.under(spot, in: window)); in \(Self.ids(all.filter { $0.frame.contains(spot) }))")
        }
        now.append("shows: \(Self.ids(all))")
        for line in lines[printed...] + now.map({ "     now  \($0)" }) { Swift.print("     trace \(line)") }
        printed = lines.count
    }

    /// The views that get a press at `spot`, innermost first.
    static func under(_ spot: CGPoint, in window: NSWindow) -> String {
        guard let content = window.contentView else { return "no content" }
        let hit = content.hitTest(content.superview?.convert(spot, from: nil) ?? spot)
        return sequence(first: hit, next: { $0?.superview }).prefix(4).map { name($0) }.joined(separator: " < ")
    }

    /// The kind of thing, without what a generic view is made of.
    static func name(_ object: AnyObject?) -> String {
        object.map { String(String(describing: type(of: $0)).prefix { $0 != "<" }) } ?? "none"
    }

    static func text(_ point: CGPoint) -> String { "(\(Int(point.x)), \(Int(point.y)))" }
    static func text(_ frame: CGRect?) -> String {
        frame.map { "(\(Int($0.minX)), \(Int($0.minY)), \(Int($0.width)) x \(Int($0.height)))" } ?? "gone"
    }

    /// The elements that have an identifier, with their places.
    private static func ids(_ elements: [Element]) -> String {
        let named = elements.compactMap { element in element.identifier.map { "\($0) \(text(element.frame))" } }
        return named.prefix(40).joined(separator: ", ") + (named.count > 40 ? " and \(named.count - 40) more" : "")
    }
}
