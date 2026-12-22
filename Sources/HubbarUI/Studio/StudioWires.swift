import HubbarCore
import SwiftUI

/// The wires between boxes, and the one being pulled. They follow a moved box on their own, so the
/// boxes are not drawn again for it.
struct StudioWires: View {
    let links: [StudioLink]
    let scene: StudioScene
    let selection: StudioSelection?
    let drags: StudioDrags

    var body: some View {
        let scene = scene.moving(drags.canvas)
        // Quiet wires: with a node selected, wires that do not touch it fade back.
        let emphasized = StudioSelection.emphasizedLinks(for: selection, in: links)
        let lines = links.map { link in
            let selected = selection == .link(link.id)
            let faded = emphasized.map { !$0.contains(link.id) } ?? false
            let (color, dashed) = Self.style(link.kind)
            return WireLines.Line(
                id: link.id, path: Self.path(of: link, in: scene),
                color: selected ? .accentColor : color.opacity(faded ? 0.15 : 0.68),
                width: selected ? 4 : 2, dash: dashed ? [6, 5] : []
            )
        }
        let pulled = drags.wire.map { wire in
            WireLines.Line(
                id: "pulled", path: Self.curve(from: wire.start, to: wire.cursor),
                color: drags.wireTarget.map { $0.refusal == nil ? Palette.used : Palette.out } ?? .accentColor,
                width: 2.5, dash: [5, 4]
            )
        }
        WireLines(lines: lines + [pulled].compactMap(\.self))
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
    }

    static func path(of link: StudioLink, in scene: StudioScene) -> CGPath {
        curve(from: scene.outputPort(link.from), to: scene.inputPort(link.to), loopsBack: link.kind == .overflow)
    }

    private static func curve(from start: CGPoint, to end: CGPoint, loopsBack: Bool = false) -> CGPath {
        let bow = loopsBack && abs(end.x - start.x) < 120
            ? max(48, abs(end.y - start.y) * 0.35)
            : max(55, abs(end.x - start.x) * 0.48)
        let path = CGMutablePath()
        path.move(to: start)
        path.addCurve(to: end, control1: CGPoint(x: start.x + bow, y: start.y), control2: CGPoint(x: end.x - bow, y: end.y))
        return path
    }

    private static func style(_ kind: StudioLink.Kind) -> (Color, dashed: Bool) {
        switch kind {
        case .members, .shows: (Palette.used, false)
        case .overflow: (Palette.tight, true)
        case .hover: (Palette.series(1), true)
        }
    }
}

/// Makes each wire clickable along its line, so it can be selected and removed.
struct StudioWireClicks: View {
    let links: [StudioLink]
    let scene: StudioScene
    let select: (StudioLink) -> Void

    var body: some View {
        ForEach(links) { link in
            let line = StudioWires.path(of: link, in: scene).copy(strokingWithWidth: 14, lineCap: .round, lineJoin: .round, miterLimit: 10)
            let box = line.boundingBoxOfPath
            Color.clear
                .frame(width: box.width, height: box.height)
                .contentShape(Path(line).offsetBy(dx: -box.minX, dy: -box.minY))
                .onTapGesture { select(link) }
                .help("Click to select this link")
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
