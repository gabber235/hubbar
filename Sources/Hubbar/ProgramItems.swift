import AppKit
import HubbarHost
import HubbarProgram
import HubbarUI
import SwiftUI

/// The menu bar items of the person's programs, beside those of the layout. Without programs there
/// are none, and nothing else of hubbar changes.
@MainActor
final class ProgramItems: NSObject, NSPopoverDelegate {
    private struct ID: Hashable { let program: String, item: String }

    @MainActor
    private final class Item {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let popover = NSPopover()
        var shown: (view: HubbarProgram.View?, problem: String?, isDark: Bool)?
    }

    private let host: ProgramHost
    private let lookInto: (String) -> Void
    private let openStudio: () -> Void
    private let refresh: () -> Void
    private var items: [ID: Item] = [:]
    private var watching: Task<Void, Never>?
    private var appearance: NSKeyValueObservation?
    private var outsideClicks: Any?

    init(host: ProgramHost, lookInto: @escaping (String) -> Void, openStudio: @escaping () -> Void, refresh: @escaping () -> Void) {
        self.host = host
        self.refresh = refresh
        self.lookInto = lookInto
        self.openStudio = openStudio
        super.init()
    }

    func start() {
        host.start()
        appearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in Task { @MainActor in self?.sync() } }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                let (changed, change) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                withObservationTracking { self?.sync() } onChange: { change.finish() }
                for await _ in changed {}
                await Task.yield()
                if self == nil { return }
            }
        }
    }

    /// Writes down what was not yet.
    func stop() { host.stop() }

    private func sync() {
        var wanted: Set<ID> = []
        for (program, runner) in host.runners {
            for name in runner.graph.items {
                let id = ID(program: program, item: name)
                wanted.insert(id)
                show(id, runner.surfaces[Surface.bar + name], problem: host.problems[program] ?? runner.problem ?? runner.unrecorded)
            }
        }
        // A program that never could be built still says so somewhere.
        for (program, problem) in host.problems where host.runners[program] == nil {
            let id = ID(program: program, item: "")
            wanted.insert(id)
            show(id, nil, problem: problem)
        }
        for (id, item) in items where !wanted.contains(id) {
            item.popover.performClose(nil)
            NSStatusBar.system.removeStatusItem(item.status)
            items[id] = nil
        }
    }

    private func show(_ id: ID, _ view: HubbarProgram.View?, problem: String?) {
        let item = items[id] ?? make(id)
        guard let button = item.status.button else { return }
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if let shown = item.shown, shown == (view, problem, isDark) { return }
        item.shown = (view, problem, isDark)
        let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let drawn = view ?? .label(id.program, style: .body, tone: .warning)
        // An item hidden on purpose leaves the menu bar, and comes back in its old place.
        item.status.isVisible = !drawn.isHidden
        button.image = ProgramPicture.bar(drawn, isDark ? .dark : .light, scale: scale)
        // The menu is one click away, so only a problem opens a tip over the item.
        button.toolTip = problem.map { "\(id.program): \($0)" }
        button.setAccessibilityLabel(drawn.spoken)
    }

    private func make(_ id: ID) -> Item {
        let item = Item()
        item.status.autosaveName = "program.\(id.program).\(id.item)"
        item.popover.behavior = .transient
        item.popover.delegate = self
        item.status.button?.target = self
        item.status.button?.action = #selector(clicked(_:))
        item.status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.status.button?.imagePosition = .imageOnly
        items[id] = item
        return item
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let (id, item) = items.first(where: { $0.value.status.button === sender }) else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { showActions(id, item) } else { toggle(id, item, sender) }
    }

    /// Opens or closes the menu of the program that shows itself in place of an item of the studio.
    func toggle(standingInFor item: String) {
        guard let program = host.replaced[item], let name = host.runners[program]?.graph.items.first else { return }
        let id = ID(program: program, item: name)
        if let item = items[id], let button = item.status.button { toggle(id, item, button) }
    }

    private func toggle(_ id: ID, _ item: Item, _ sender: NSStatusBarButton) {
        if item.popover.isShown { return item.popover.performClose(sender) }
        closeAll()
        let controller = NSHostingController(rootView: LiveMenu(host: host, program: id.program, item: id.item, tallest: (sender.window?.screen?.visibleFrame.height ?? 720) - 36, controls: controls(id)))
        controller.sizingOptions = .preferredContentSize
        item.popover.contentViewController = controller
        item.popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        NSApp.activate()
        controller.view.window?.makeKey()
        host.runners[id.program]?.menu(id.item, isOpen: true)
    }

    private func controls(_ id: ID) -> ProgramMenu.Controls {
        // Going somewhere else closes the menu first, as the studio's menus do.
        func leaving(_ go: @escaping () -> Void) -> () -> Void {
            { [weak self] in
                self?.closeAll()
                go()
            }
        }
        return .init(
            openStudio: leaving(openStudio), lookInto: leaving { [lookInto] in lookInto(id.program) }, refresh: { [weak self] in self?.readNow(id) },
            quit: { NSApp.terminate(nil) }, close: { [weak self] in self?.closeAll() }
        )
    }

    private func readNow(_ id: ID) {
        host.runners[id.program]?.refresh()
        refresh()
    }

    private func showActions(_ id: ID, _ item: Item) {
        closeAll()
        let menu = MenuBarItemMenu.make(
            "Look into \(id.program)", symbol: "magnifyingglass", own: { [lookInto] in lookInto(id.program) }, openStudio: openStudio,
            refresh: { [weak self] in self?.readNow(id) }, quit: { NSApp.terminate(nil) }
        )
        // Set only while it is open, so a plain click still opens the program's own menu.
        item.status.menu = menu
        item.status.button?.performClick(nil)
        item.status.menu = nil
    }

    private func closeAll() { for item in items.values where item.popover.isShown { item.popover.performClose(nil) } }

    // As for the layout's items: a transient popover misses clicks outside while hubbar isn't active.
    func popoverWillShow(_ notification: Notification) {
        guard outsideClicks == nil else { return }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in Task { @MainActor in self?.closeAll() } }
    }

    func popoverDidClose(_ notification: Notification) {
        // A question nobody can see is not left standing.
        for runner in host.runners.values { runner.declineAll() }
        for (id, item) in items where item.popover === notification.object as? NSPopover { host.runners[id.program]?.menu(id.item, isOpen: false) }
        guard !items.values.contains(where: \.popover.isShown) else { return }
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
    }
}

/// The open menu of a program. It finds the program by name each time, so it goes on when a changed
/// one takes over.
private struct LiveMenu: SwiftUI.View {
    let host: ProgramHost
    let program: String
    let item: String
    let tallest: CGFloat
    let controls: ProgramMenu.Controls

    var body: some SwiftUI.View {
        let runner = host.runners[program]
        ProgramMenu(
            runner?.surfaces[Surface.menu + item], problem: host.problems[program] ?? runner?.problem ?? runner?.unrecorded,
            question: runner?.questions.first.map { ProgramQuestion($0.words) }, controls: controls, tallest: tallest, answer: { runner?.answer($0) }, press: { runner?.press($0) }
        )
    }
}
