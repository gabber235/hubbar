import HubbarCore
import SwiftUI

/// The way one wire takes between two boxes.
struct WireRoute {
    let line: CGPath
    /// The point at its end, for a wire that ends at an edge without a dot.
    var arrow: CGPath?
    let middle: CGPoint

    /// Out of the right of one box and into the left of another.
    static func across(from start: CGPoint, to end: CGPoint) -> WireRoute {
        let bow = max(55, abs(end.x - start.x) * 0.48)
        return curve(from: start, bend: CGPoint(x: start.x + bow, y: start.y), CGPoint(x: end.x - bow, y: end.y), to: end)
    }

    /// Straight up or down between two boxes in one column.
    static func along(from start: CGPoint, to end: CGPoint) -> WireRoute {
        let back: CGFloat = end.y > start.y ? -1 : 1
        let line = CGMutablePath()
        line.move(to: start)
        line.addLine(to: end)
        return WireRoute(line: line, arrow: head(at: end, wing: CGSize(width: 5, height: 6 * back), upright: true), middle: CGPoint(x: end.x, y: (start.y + end.y) / 2))
    }

    /// Out of the right of a box and back into the right of another one, past what lies between.
    static func around(from start: CGPoint, to end: CGPoint) -> WireRoute {
        let bow = max(start.x, end.x) + min(110, 44 + abs(end.y - start.y) * 0.12)
        var route = curve(from: start, bend: CGPoint(x: bow, y: start.y), CGPoint(x: bow, y: end.y), to: end)
        route.arrow = head(at: end, wing: CGSize(width: 6, height: 5), upright: false)
        return route
    }

    private static func curve(from start: CGPoint, bend first: CGPoint, _ second: CGPoint, to end: CGPoint) -> WireRoute {
        let line = CGMutablePath()
        line.move(to: start)
        line.addCurve(to: end, control1: first, control2: second)
        return WireRoute(line: line, middle: CGPoint(
            x: (start.x + 3 * first.x + 3 * second.x + end.x) / 8, y: (start.y + 3 * first.y + 3 * second.y + end.y) / 8
        ))
    }

    private static func head(at tip: CGPoint, wing: CGSize, upright: Bool) -> CGPath {
        let head = CGMutablePath()
        head.move(to: CGPoint(x: tip.x + wing.width, y: tip.y + wing.height))
        head.addLine(to: tip)
        head.addLine(to: upright ? CGPoint(x: tip.x - wing.width, y: tip.y + wing.height) : CGPoint(x: tip.x + wing.width, y: tip.y - wing.height))
        return head
    }
}

extension StudioScene {
    func route(_ link: StudioLink) -> WireRoute {
        let from = frame(link.from), to = frame(link.to)
        // A budget that hands over to one in its own column would loop back behind both cards.
        guard link.kind == .overflow, min(from.maxX, to.maxX) - max(from.minX, to.minX) > min(from.width, to.width) / 2 else {
            return .across(from: outputPort(link.from), to: inputPort(link.to))
        }
        let down = to.midY > from.midY
        let x = max(from.minX, to.minX) + 28
        let gap = CGRect(x: x - 1, y: min(from.maxY, to.maxY), width: 2, height: max(0, max(from.minY, to.minY) - min(from.maxY, to.maxY)))
        let blocked = gap.height < 8 || nodes.contains { $0 != link.from && $0 != link.to && frame($0).intersects(gap) }
        if blocked { return .around(from: outputPort(link.from), to: CGPoint(x: to.maxX + 8, y: to.minY + Self.portY(link.to) + 14)) }
        return .along(from: CGPoint(x: x, y: down ? from.maxY : from.minY), to: CGPoint(x: x, y: down ? to.minY - 2 : to.maxY + 2))
    }
}

/// The wires between boxes, and the one being pulled. They follow a moved box on their own, so the
/// boxes are not drawn again for it. Teal is numbers on their way to a menu, indigo is what a budget
/// uses next, and grey opens a panel.
struct StudioWires: View {
    let links: [StudioLink]
    let scene: StudioScene
    let selection: StudioSelection?
    let drags: StudioDrags

    var body: some View {
        let scene = scene.moving(drags.canvas)
        // Quiet wires: with a node selected, wires that do not touch it fade back.
        let emphasized = StudioSelection.emphasizedLinks(for: selection, in: links)
        let lines = links.flatMap { link -> [WireLines.Line] in
            let route = scene.route(link)
            let selected = selection == .link(link.id), hovered = drags.hoveredWire == link.id
            let faded = !hovered && emphasized.map { !$0.contains(link.id) } ?? false
            let (own, dash) = Self.style(link.kind)
            let color = selected ? Color.accentColor : own.opacity(faded ? 0.22 : hovered ? 1 : 0.88)
            let width: CGFloat = selected ? 4 : hovered ? 3.5 : 2.5
            var lines = [
                // The canvas shows around each wire, so where two cross it is clear which goes where.
                WireLines.Line(id: "\(link.id) edge", path: route.line, color: Ground.canvas, width: width + 5, dash: []),
                WireLines.Line(id: link.id, path: route.line, color: color, width: width, dash: dash),
            ]
            if let arrow = route.arrow { lines.append(WireLines.Line(id: "\(link.id) arrow", path: arrow, color: color, width: width, dash: [])) }
            return lines
        }
        let pulled = drags.wire.map { wire in
            WireLines.Line(
                id: "pulled", path: WireRoute.across(from: wire.start, to: wire.cursor).line,
                color: drags.wireTarget.map { $0.refusal == nil ? Palette.used : Palette.out } ?? .accentColor,
                width: 3, dash: [5, 5]
            )
        }
        WireLines(lines: lines + [pulled].compactMap(\.self))
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
    }

    private static func style(_ kind: StudioLink.Kind) -> (Color, dash: [CGFloat]) {
        switch kind {
        case .members, .shows: (Palette.used, [])
        case .overflow, .credits: (Palette.series(1), [7, 6])
        case .hover: (Palette.series(3), [1, 6])
        }
    }
}

/// Makes each wire clickable along its line, so it can be selected and removed.
struct StudioWireClicks: View {
    let links: [StudioLink]
    let scene: StudioScene
    let drags: StudioDrags
    let select: (StudioLink) -> Void

    var body: some View {
        ForEach(links) { link in
            let line = scene.route(link).line.copy(strokingWithWidth: 16, lineCap: .round, lineJoin: .round, miterLimit: 10)
            let box = line.boundingBoxOfPath
            Color.clear
                .frame(width: box.width, height: box.height)
                .contentShape(Path(line).offsetBy(dx: -box.minX, dy: -box.minY))
                .onTapGesture { select(link) }
                .onHover { inside in
                    if inside { drags.hoveredWire = link.id } else if drags.hoveredWire == link.id { drags.hoveredWire = nil }
                }
                .offset(x: box.minX, y: box.minY)
        }
    }
}

/// Lines drawn as shape layers. A bitmap as large as the canvas would take hundreds of megabytes
/// when zoomed in; a shape layer has none and stays sharp at every zoom.
private struct WireLines: NSViewRepresentable {
    struct Line {
        let id: String
        let path: CGPath
        let color: Color
        let width: CGFloat
        let dash: [CGFloat]
    }

    let lines: [Line]

    func makeNSView(context: Context) -> LinesView { LinesView() }

    func updateNSView(_ view: LinesView, context: Context) {
        view.show(lines.map { ($0, $0.color.resolve(in: context.environment).cgColor) }, animated: context.transaction.animation != nil && !context.transaction.disablesAnimations)
    }

    final class LinesView: NSView {
        private var layers: [String: CAShapeLayer] = [:]

        override var isFlipped: Bool { true }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            clipsToBounds = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        func show(_ lines: [(Line, CGColor)], animated: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let gone = Set(layers.keys).subtracting(lines.map(\.0.id))
            for id in gone { layers.removeValue(forKey: id)?.removeFromSuperlayer() }
            for (order, (line, color)) in lines.enumerated() {
                let shape = layers[line.id] ?? CAShapeLayer()
                if shape.superlayer == nil {
                    shape.fillColor = nil
                    shape.lineCap = .round
                    layer?.addSublayer(shape)
                    layers[line.id] = shape
                } else if animated, shape.path != line.path {
                    // Boxes glide to their new spots, and their wires with them.
                    let move = CABasicAnimation(keyPath: "path")
                    move.fromValue = shape.presentation()?.path ?? shape.path
                    move.duration = 0.3
                    move.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                    shape.add(move, forKey: "path")
                }
                shape.zPosition = CGFloat(order)
                shape.path = line.path
                shape.strokeColor = color
                shape.lineWidth = line.width
                shape.lineDashPattern = line.dash.isEmpty ? nil : line.dash.map { NSNumber(value: Double($0)) }
            }
        }
    }
}
