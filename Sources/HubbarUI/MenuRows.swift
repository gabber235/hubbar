import HubbarCore
import SwiftUI

/// The rows of an open menu for the keyboard: the arrows go from one to the next, which shows its
/// details as pointing at it does, and Return opens it in the studio.
@MainActor @Observable
final class MenuRows {
    struct Row {
        var frame: CGRect
        /// Shows or hides its details.
        var details: (Bool) -> Void
        var open: () -> Void
    }

    /// The row the keyboard is at.
    private(set) var picked: String?
    /// Opens a box in the studio, or the studio as it is. Nil where the menu can't.
    @ObservationIgnored var openInStudio: ((StudioSelection?) -> Void)?
    @ObservationIgnored private var rows: [String: Row] = [:]

    func set(_ row: Row, for id: String) { rows[id] = row }

    func remove(_ id: String) {
        rows[id] = nil
        if picked == id { picked = nil }
    }

    /// Goes to the next row that way. The first press goes to the top of the menu, or to its end when
    /// going up. False when nothing lies that way.
    @discardableResult
    func go(_ direction: StudioDirection) -> Bool {
        let next: String?
        if let picked, let row = rows[picked] {
            next = direction.next(from: row.frame, in: rows.map { ($0.key, $0.value.frame) })
        } else {
            let order = rows.sorted { ($0.value.frame.minX, $0.value.frame.minY) < ($1.value.frame.minX, $1.value.frame.minY) }
            next = direction == .up ? order.last?.key : order.first?.key
        }
        guard let next else { return false }
        pick(next)
        return true
    }

    func openPicked() {
        if let picked { rows[picked]?.open() }
    }

    /// Lets go of the picked row, as when the pointer takes over. False when none was.
    @discardableResult
    func letGo() -> Bool {
        guard picked != nil else { return false }
        pick(nil)
        return true
    }

    private func pick(_ id: String?) {
        if let picked, id == nil { rows[picked]?.details(false) }
        picked = id
        if let id { rows[id]?.details(true) }
    }
}

extension EnvironmentValues {
    @Entry var menuRows: MenuRows?
}

extension View {
    /// Makes this a row the menu's arrows go to. `details` shows what pointing at it shows.
    func menuRow(_ id: String, details: @escaping (Bool) -> Void = { _ in }, open: @escaping () -> Void) -> some View {
        modifier(MenuRow(id: id, details: details, open: open))
    }
}

private struct MenuRow: ViewModifier {
    let id: String
    let details: (Bool) -> Void
    let open: () -> Void
    @Environment(\.menuRows) private var rows
    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        if let rows {
            // Told anew each time it is drawn, so its actions are never from an earlier drawing.
            let _ = frame.map { rows.set(MenuRows.Row(frame: $0, details: details, open: open), for: id) }
            let picked = rows.picked == id
            content
                .background {
                    if picked {
                        Corner.shape(7).fill(Color.accentColor.opacity(0.16))
                            .overlay { Corner.shape(7).strokeBorder(Color.accentColor.opacity(0.7)) }
                            .padding(.horizontal, -8)
                    }
                }
                .accessibilityAddTraits(picked ? .isSelected : [])
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(hoverHostSpace)) } action: { frame = $0 }
                .onDisappear { rows.remove(id) }
                .id(id)
        } else {
            content
        }
    }
}

extension Block.Subject {
    /// The box in the studio that this is about.
    var studioBox: StudioSelection? {
        guard case let .one(topic, id) = self else { return nil }
        return switch topic {
        case .budget: .pool(id)
        case .machine, .credit: .source(id)
        case .account: nil
        }
    }
}
