import AppKit
import HubbarCore
import SwiftUI

/// The moving part of the studio. SwiftUI draws the world once, into a view of its own, and AppKit
/// moves that view: a step of a pan or zoom only changes one layer's transform, and no view is
/// built, laid out or drawn again.
struct CanvasSurface<Content: View>: NSViewRepresentable {
    let camera: StudioCamera
    /// A two finger double tap at a point of the canvas view.
    let smartZoom: (CGPoint) -> Void
    /// A press on nothing but canvas.
    let tap: () -> Void
    /// A right click on the bare canvas, at a point of the canvas view.
    let openMenu: (CGPoint) -> Void
    /// A drag on nothing but canvas, from where it began to where it is; false when it moves the
    /// canvas.
    let dragBare: (CGPoint, CGPoint) -> Bool
    let dragBareEnded: () -> Void
    /// The menu of what lies at a point of the canvas view, if anything there has one.
    let contextMenu: (CGPoint) -> NSMenu?
    /// Built by the studio, not in here: the studio's own state only redraws what the studio reads.
    let content: Content

    /// Feeds the world its content. A view inside the world keeps its state from one update to the
    /// next, and an animation of the outer studio carries into it.
    @MainActor @Observable
    final class Feed {
        var surface: CanvasSurface
        fileprivate var surroundings: Surroundings

        init(_ surface: CanvasSurface, _ environment: EnvironmentValues) {
            self.surface = surface
            surroundings = Surroundings(environment)
        }
    }

    final class Coordinator {
        var feed: Feed?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> CanvasSurfaceView {
        let feed = Feed(self, context.environment)
        context.coordinator.feed = feed
        let host = CanvasHost(rootView: CanvasWorld(feed: feed))
        host.safeAreaRegions = []
        host.sizingOptions = []
        let view = CanvasSurfaceView(camera: camera, host: host)
        host.laidOut = { [weak view] in view?.sharpen() }
        feed.surface.update(view, in: context.environment)
        camera.attach(view)
        return view
    }

    func updateNSView(_ view: CanvasSurfaceView, context: Context) {
        update(view, in: context.environment)
        withTransaction(context.transaction) {
            context.coordinator.feed?.surface = self
            let surroundings = Surroundings(context.environment)
            if context.coordinator.feed?.surroundings != surroundings { context.coordinator.feed?.surroundings = surroundings }
        }
    }

    static func dismantleNSView(_ view: CanvasSurfaceView, coordinator: Coordinator) {
        view.teardown()
    }

    private func update(_ view: CanvasSurfaceView, in environment: EnvironmentValues) {
        view.grid.color = CanvasGrid.color(in: environment)
        view.smartZoom = smartZoom
        view.contextMenu = contextMenu
    }
}

/// What the world takes from around the studio. The rest, such as the appearance and whether
/// VoiceOver reads it, its view has from the window. Handing over the whole environment instead
/// would make SwiftUI set every text on the canvas again each time something is picked, since it
/// can't tell that nothing in it changed.
private struct Surroundings: ViewModifier, Equatable {
    let locale: Locale
    let calendar: Calendar
    let timeZone: TimeZone
    let direction: LayoutDirection
    let typeSize: DynamicTypeSize
    let enabled: Bool

    init(_ environment: EnvironmentValues) {
        locale = environment.locale
        calendar = environment.calendar
        timeZone = environment.timeZone
        direction = environment.layoutDirection
        typeSize = environment.dynamicTypeSize
        enabled = environment.isEnabled
    }

    func body(content: Content) -> some View {
        content
            .environment(\.locale, locale)
            .environment(\.calendar, calendar)
            .environment(\.timeZone, timeZone)
            .environment(\.layoutDirection, direction)
            .environment(\.dynamicTypeSize, typeSize)
            .disabled(!enabled)
    }
}

/// The studio's coordinate spaces.
enum StudioSpace {
    /// The whole studio, from its top left.
    static let root = "studio-root"
    /// The canvas's view, from its top left: the world as it shows on screen. Drags are measured
    /// here, so how far one has to go does not depend on the zoom.
    static let canvas = "studio-canvas"
    /// The world, in which positions on the canvas are saved.
    static let world = "studio-world"
}

private struct CanvasWorld<Content: View>: View {
    let feed: CanvasSurface<Content>.Feed

    var body: some View {
        let surface = feed.surface
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(perform: surface.tap)
            .gesture(
                // The surface moves the camera itself, from the pointer on screen: this only tells
                // it that the press was on nothing but canvas.
                DragGesture(minimumDistance: 3, coordinateSpace: .local)
                    .onChanged { if !surface.dragBare($0.startLocation, $0.location) { surface.camera.panFromPress() } }
                    .onEnded { _ in surface.dragBareEnded() }
            )
            .overlay { CanvasMenuClick(open: surface.openMenu) }
            // Over it rather than beside it, so the world never makes this larger than the window.
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) { surface.content }
                    // One fixed proposal, so no box ever lays out by the size of the window.
                    .frame(width: 1200, height: 800, alignment: .topLeading)
                    .coordinateSpace(name: StudioSpace.world)
                    .modifier(Rested(camera: surface.camera))
            }
            .coordinateSpace(name: StudioSpace.canvas)
            .modifier(feed.surroundings)
    }
}

/// Puts the world where the camera last came to rest. SwiftUI has to know this itself: it takes no
/// notice of a scale AppKit gives its view, and would look for a click in the wrong place.
private struct Rested: ViewModifier {
    let camera: StudioCamera

    func body(content: Content) -> some View {
        content
            .scaleEffect(camera.resting.zoom, anchor: .topLeading)
            .offset(x: camera.resting.pan.width, y: camera.resting.pan.height)
            // The layers already show it there; gliding to it would show the move twice.
            .transaction(value: camera.resting) { $0.animation = nil }
    }
}

private final class CanvasHost<Root: View>: NSHostingView<Root>, KeyboardFloor {
    var laidOut: () -> Void = {}

    override func layout() {
        super.layout()
        laidOut()
    }

    /// A first click works on the canvas wherever it works in the rest of the studio.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        sequence(first: superview, next: { $0?.superview }).contains { $0?.acceptsFirstMouse(for: event) == true }
    }
}

/// A view that moves what it shows without telling SwiftUI, so what it holds reports its old place
/// until the view comes to rest. Tests and plays wait for that before they aim.
@MainActor
public protocol MovingView: NSView {
    var isMoving: Bool { get }
}

/// Counts from the top left, as the canvas does.
class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Shows the world through the camera, and hands every scroll, pinch, press and studio key to it.
///
/// While the canvas moves, only a layer transform changes. The views then still believe the world is
/// where it last came to rest, so clicks would miss; at rest, and before any press lands, SwiftUI
/// takes over the camera's place and the transform goes.
final class CanvasSurfaceView: NSView, CanvasScreen, MovingView {
    let grid = CanvasGridView()
    var contextMenu: (CGPoint) -> NSMenu? = { _ in nil }
    var smartZoom: (CGPoint) -> Void = { _ in }

    private let camera: StudioCamera
    private let mover: NSView = FlippedView()
    private let host: NSView
    /// Where the views believe the world is.
    private var settled = CanvasViewport()
    private var clock: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var monitor: Any?
    private var cursor: NSCursor?
    /// The scale text was last drawn at, relative to the display's.
    private var sharpness: CGFloat = 1
    private var sharpening: Task<Void, Never>?
    /// SwiftUI is laying the world out where the canvas came to rest.
    private var takingOver = false

    init(camera: StudioCamera, host: NSView) {
        self.camera = camera
        self.host = host
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        mover.addSubview(host)
        addSubview(grid)
        addSubview(mover)
        mover.wantsLayer = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        for view in [grid, mover, host] { view.frame = bounds }
        show(camera.viewport)
    }

    // MARK: Showing the camera

    var isMoving: Bool { camera.isMoving }
    var isWatched: Bool { window?.isVisible == true && window?.screen != nil }

    func show(_ viewport: CanvasViewport) {
        let scale = viewport.zoom / settled.zoom
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        grid.show(viewport)
        mover.layer?.sublayerTransform = CATransform3DMakeAffineTransform(CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: viewport.pan.width - settled.pan.width * scale, ty: viewport.pan.height - settled.pan.height * scale
        ))
        CATransaction.commit()
    }

    func rest(at viewport: CanvasViewport) {
        guard viewport != settled else { return }
        settled = viewport
        // In one go with the transform, or the world would jump for a frame.
        takingOver = true
        if window != nil { host.layoutSubtreeIfNeeded() }
        takingOver = false
        show(viewport)
        sharpen()
    }

    /// Draws text at the zoom it shows at. SwiftUI draws for the display's own scale, which is soft
    /// once magnified. Soft text in view is drawn again at once; text out of view, or sharper than
    /// it has to be, a little at a time while nothing else happens. Only layers that draw themselves
    /// are touched: the others hold pictures and charts made elsewhere, and asking those to draw
    /// again empties them.
    func sharpen() {
        guard !takingOver, let backing = window?.backingScaleFactor, let root = host.layer, let view = layer else { return }
        let wanted = max(1, settled.zoom)
        guard wanted != 1 || sharpness != 1 else { return }
        sharpness = wanted
        let scale = wanted * backing
        let plain = class_getMethodImplementation(CALayer.self, #selector(CALayer.draw(in:)))
        var later: [CALayer] = []
        func visit(_ layer: CALayer) {
            if layer.contents != nil, layer.contentsScale != scale,
               class_getMethodImplementation(type(of: layer), #selector(CALayer.draw(in:))) != plain {
                if layer.contentsScale < scale, view.convert(layer.bounds, from: layer).intersects(view.bounds) {
                    layer.contentsScale = scale
                    layer.setNeedsDisplay()
                } else {
                    later.append(layer)
                }
            }
            layer.sublayers?.forEach(visit)
        }
        visit(root)
        sharpenLater(later, scale: scale)
    }

    private func sharpenLater(_ layers: [CALayer], scale: CGFloat) {
        sharpening?.cancel()
        sharpening = layers.isEmpty ? nil : Task { [weak self] in
            var rest = layers[...]
            while !rest.isEmpty {
                try? await Task.sleep(for: .milliseconds(30))
                guard let self, !Task.isCancelled else { return }
                // A hand on the canvas comes first; it comes to rest, and asks for this, again.
                if isMoving { return }
                let start = CACurrentMediaTime()
                while CACurrentMediaTime() - start < 0.004, let layer = rest.popFirst() {
                    // SwiftUI may have taken it away since.
                    guard layer.superlayer != nil, layer.contents != nil else { continue }
                    layer.contentsScale = scale
                    layer.setNeedsDisplay()
                    layer.displayIfNeeded()
                }
            }
        }
    }

    func runClock(_ on: Bool) {
        guard on != (clock != nil) else { return }
        clock?.invalidate()
        clock = on ? displayLink(target: self, selector: #selector(tick)) : nil
        lastTick = CACurrentMediaTime()
        clock?.add(to: .main, forMode: .common)
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        // A stalled frame moves on by one ordinary step instead of leaping.
        camera.tick(min(now - lastTick, 1.0 / 30))
        lastTick = now
    }

    // MARK: Input

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return teardown() }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .scrollWheel, .magnify, .smartMagnify, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .otherMouseDown, .otherMouseDragged, .otherMouseUp, .keyDown, .keyUp,
        ]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(letGo), name: NSWindow.didResignKeyNotification, object: window)
    }

    isolated deinit { teardown() }

    func teardown() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        sharpening?.cancel()
        runClock(false)
        NotificationCenter.default.removeObserver(self)
        letGo()
    }

    @objc private func letGo() {
        camera.letGo()
        showCursor()
    }

    /// Hands an event to the camera first. Returns nil when the canvas took it.
    func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        // The space bar writes in a field and presses the control that has the keyboard.
        let busy = event.type == .keyDown && (Shortcut.isTyping(in: window) || KeyboardReach.holdsControl(in: window))
        let point = convert(event.locationInWindow, from: nil)
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), bounds.contains(point) {
            // A panel over the canvas takes its own presses; the canvas moves on under it.
            guard isBare(event.locationInWindow, in: window) || event.type == .otherMouseDown else { return event }
            camera.settle()
            if StudioAddSpot.opensMenu(event.type, flags: event.modifierFlags), let menu = contextMenu(point) {
                StudioMenu.show(menu, event, self)
                return nil
            }
        }
        guard !busy, let input = CanvasInputEvent(event, at: point) else { return event }
        let answer = camera.handle(input) { delta in
            self.scrollAreaMoves(by: delta, at: event.locationInWindow, in: window)
        }
        showCursor()
        switch answer {
        case .pass: return event
        case .take: return nil
        case let .smartZoom(point):
            smartZoom(point)
            return nil
        }
    }

    /// Whether the canvas itself lies at `location` in the window, not a panel floating over it.
    private func isBare(_ location: CGPoint, in window: NSWindow) -> Bool {
        guard let content = window.contentView else { return false }
        let hit = content.hitTest(content.superview?.convert(location, from: nil) ?? location)
        return hit?.isDescendant(of: self) == true
    }

    /// Whether a scroll area at `location` still has room to move by `delta` (or any way at all,
    /// for a gesture that has not moved yet). SwiftUI answers AppKit's hit test with its hosting
    /// view, so this looks for the scroll areas themselves, which are real scroll views (a SwiftUI
    /// ScrollView is one on macOS; the studio scroll film fails if that changes).
    private func scrollAreaMoves(by delta: CGSize, at location: CGPoint, in window: NSWindow) -> Bool {
        // The world's views still believe they are where the canvas last rested.
        let shown = camera.viewport.worldPoint(for: convert(location, from: nil))
        let rested = convert(settled.screenPoint(for: shown), to: nil)
        let bare = isBare(location, in: window)

        func search(_ view: NSView) -> Bool {
            // A panel over the canvas hides the editors under it.
            if view.isHidden || (view === self && !bare) { return false }
            if let area = view as? NSScrollView, area.convert(area.bounds, to: nil).contains(bare ? rested : location), area.hasRoom(for: delta) {
                return true
            }
            return view.subviews.contains(where: search)
        }
        return (bare ? self : window.contentView).map(search) ?? false
    }

    private func showCursor() {
        let next: NSCursor? = camera.isPanning ? .closedHand : camera.spaceHeld ? .openHand : nil
        guard next != cursor else { return }
        if cursor != nil { NSCursor.pop() }
        next?.push()
        cursor = next
    }
}

private extension NSScrollView {
    /// Whether the content can move by `delta`, judged along the way it mostly goes.
    func hasRoom(for delta: CGSize) -> Bool {
        guard let documentView else { return false }
        let content = documentView.frame, shown = contentView.bounds
        func room(_ delta: CGFloat, before: CGFloat, after: CGFloat) -> Bool {
            delta == 0 ? before + after > 1 : (delta > 0 ? before : after) > 1
        }
        let above = shown.minY - content.minY, below = content.maxY - shown.maxY
        let vertical = room(delta.height, before: documentView.isFlipped ? above : below, after: documentView.isFlipped ? below : above)
        let horizontal = room(delta.width, before: shown.minX - content.minX, after: content.maxX - shown.maxX)
        if delta == .zero { return vertical || horizontal }
        return abs(delta.width) > abs(delta.height) ? horizontal : vertical
    }
}

// MARK: Dots

/// The dots behind the canvas. They lie on the world, so they move and spread with it, and thin
/// out by half whenever zooming out would crowd them.
final class CanvasGridView: FlippedView {
    private let dots = CAShapeLayer()
    private var shown = CanvasViewport()
    private var drawn: (step: CGFloat, size: CGSize) = (0, .zero)

    var color: CGColor? {
        get { dots.strokeColor }
        set { if dots.strokeColor != newValue { dots.strokeColor = newValue } }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        dots.fillColor = nil
        dots.lineWidth = 2
        dots.lineCap = .round
        layer?.addSublayer(dots)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    /// How far apart the dots are on screen at `zoom`.
    nonisolated static func step(at zoom: CGFloat) -> CGFloat {
        var step = 24 * zoom
        while step < 14 { step *= 2 }
        return step
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        show(shown)
    }

    func show(_ viewport: CanvasViewport) {
        shown = viewport
        let step = Self.step(at: viewport.zoom)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if drawn != (step, bounds.size) {
            drawn = (step, bounds.size)
            // Rows of dashes with no length and round ends: dots, for the price of a few lines.
            let rows = CGMutablePath()
            for row in stride(from: -step, through: bounds.height + step, by: step) {
                rows.move(to: CGPoint(x: -step, y: row))
                rows.addLine(to: CGPoint(x: bounds.width + step, y: row))
            }
            dots.lineDashPattern = [0, NSNumber(value: Double(step))]
            dots.path = rows
        }
        func shift(_ pan: CGFloat) -> CGFloat { pan - (pan / step).rounded(.down) * step }
        dots.position = CGPoint(x: shift(viewport.pan.width), y: shift(viewport.pan.height))
        CATransaction.commit()
    }
}

/// The dots alone, behind the starting points of an empty studio.
struct CanvasGrid: NSViewRepresentable {
    func makeNSView(context: Context) -> CanvasGridView { CanvasGridView() }

    func updateNSView(_ view: CanvasGridView, context: Context) {
        view.color = Self.color(in: context.environment)
        view.show(CanvasViewport())
    }

    static func color(in environment: EnvironmentValues) -> CGColor {
        Color.primary.opacity(0.13).resolve(in: environment).cgColor
    }
}
