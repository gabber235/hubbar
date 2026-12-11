import Foundation

/// The color family of a canvas area. A few calm choices, so areas group things without shouting.
public enum CanvasTint: String, Codable, Sendable, CaseIterable {
    case indigo, green, gray, orange
}

/// A titled, tinted rectangle behind the nodes that groups them ("Coding", "Machines"). Dragging it
/// carries what lies inside (`CanvasLayout.movingArea`).
public struct CanvasArea: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var tint: CanvasTint

    public init(
        id: String = UUID().uuidString,
        title: String = "New area",
        x: Double,
        y: Double,
        width: Double = 480,
        height: Double = 320,
        tint: CanvasTint = .indigo
    ) {
        self.id = id
        self.title = title
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.tint = tint
    }

    /// Whether `point` lies inside. The right and bottom edges belong to the space beside the area,
    /// so two areas that touch never both claim a node.
    public func contains(_ point: CanvasPoint) -> Bool {
        point.x >= x && point.x < x + width && point.y >= y && point.y < y + height
    }
}

/// A sticky note on the canvas. Its first line is its title.
public struct CanvasNote: Codable, Equatable, Sendable, Identifiable {
    public static let defaultWidth: Double = 190

    public var id: String
    public var text: String
    public var x: Double
    public var y: Double
    public var width: Double

    public init(id: String = UUID().uuidString, text: String = "", x: Double, y: Double, width: Double = CanvasNote.defaultWidth) {
        self.id = id
        self.text = text
        self.x = x
        self.y = y
        self.width = width
    }

    /// The first line, trimmed.
    public var title: String {
        lines.first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }

    /// Everything after the first line.
    public var body: String {
        lines.dropFirst().joined(separator: "\n")
    }

    private var lines: [Substring] {
        text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
    }
}

/// Where the canvas looks: the pan in viewport points and the zoom, as `CanvasViewport` holds them.
public struct CanvasCamera: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var zoom: Double

    public init(x: Double, y: Double, zoom: Double) {
        self.x = x
        self.y = y
        self.zoom = zoom
    }
}

/// A camera saved by name, so a part of a large canvas is one click away.
public struct CanvasView: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var camera: CanvasCamera

    public init(id: String = UUID().uuidString, name: String, camera: CanvasCamera) {
        self.id = id
        self.name = name
        self.camera = camera
    }
}

public extension CanvasLayout {
    /// The layout with the area moved by `delta`, carrying every node and note whose top left point
    /// lies inside the area's old rectangle. A node counts by its saved position, so a node that was
    /// never placed (it has no entry in `positions` and sits at its default spot) is not carried;
    /// the studio saves the spots it draws before it moves an area, so this holds for what is seen.
    func movingArea(_ id: String, by delta: CanvasPoint) -> CanvasLayout {
        guard let index = areas.firstIndex(where: { $0.id == id }) else { return self }
        let old = areas[index]
        var next = self
        next.areas[index].x += delta.x
        next.areas[index].y += delta.y
        for (node, point) in positions where old.contains(point) {
            next.positions[node] = CanvasPoint(x: point.x + delta.x, y: point.y + delta.y)
        }
        for noteIndex in next.notes.indices where old.contains(CanvasPoint(x: notes[noteIndex].x, y: notes[noteIndex].y)) {
            next.notes[noteIndex].x += delta.x
            next.notes[noteIndex].y += delta.y
        }
        return next
    }

    /// Adds a new area centered on `center`, tinted next in line, and returns its id.
    @discardableResult
    mutating func addArea(centeredOn center: CanvasPoint) -> String {
        let tint = CanvasTint.allCases[areas.count % CanvasTint.allCases.count]
        let area = CanvasArea(x: center.x - 240, y: center.y - 160, tint: tint)
        areas.append(area)
        return area.id
    }

    /// Adds an empty note centered on `center` and returns its id.
    @discardableResult
    mutating func addNote(centeredOn center: CanvasPoint) -> String {
        let note = CanvasNote(x: center.x - CanvasNote.defaultWidth / 2, y: center.y - 50)
        notes.append(note)
        return note.id
    }

    /// Removes an area. What was inside stays where it is.
    mutating func removeArea(_ id: String) {
        areas.removeAll { $0.id == id }
    }

    mutating func removeNote(_ id: String) {
        notes.removeAll { $0.id == id }
    }

    /// Saves `camera` as "View N", numbered after the highest "View N" there is, and returns its id.
    @discardableResult
    mutating func saveView(_ camera: CanvasCamera) -> String {
        let highest = views.compactMap { view in
            view.name.hasPrefix("View ") ? Int(view.name.dropFirst(5)) : nil
        }.max() ?? 0
        let view = CanvasView(name: "View \(highest + 1)", camera: camera)
        views.append(view)
        return view.id
    }

    /// Renames a saved view. A blank name keeps the old one, so a view never loses its label.
    mutating func renameView(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = views.firstIndex(where: { $0.id == id }) else { return }
        views[index].name = trimmed
    }

    mutating func removeView(_ id: String) {
        views.removeAll { $0.id == id }
    }
}
