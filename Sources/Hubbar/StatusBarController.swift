import AppKit
import HubbarCore
import HubbarUI
import SwiftUI

/// Manages 1..N dynamic macOS menu bar items (`NSStatusItem`), one per `MenuBarEntry` in
/// `AppModel.layout.items`. Each item renders its own live `MenuBarStrip` and opens its own
/// `NSPopover` hosting `MenuView(content:entry:)`.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    /// The items a program shows in the studio's stead.
    private let replaced: @MainActor () -> Set<String>
    private let openStudioWindow: (StudioSelection?) -> Void
    private var entries: [String: ItemHost] = [:]
    private var observationTask: Task<Void, Never>?
    private var appearanceObservation: NSKeyValueObservation?
    /// Watches clicks in other apps while a popover is open; see `popoverWillShow`.
    private var outsideClickMonitor: Any?

    init(model: AppModel, replaced: @escaping @MainActor () -> Set<String> = { [] }, openStudioWindow: @escaping (StudioSelection?) -> Void) {
        self.model = model
        self.replaced = replaced
        self.openStudioWindow = openStudioWindow
        super.init()
    }

    func start() {
        sync()
        appearanceObservation?.invalidate()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.sync() }
        }
        observationTask?.cancel()
        observationTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let stream = AsyncStream<Void>(bufferingPolicy: .bufferingNewest(1)) { continuation in
                    withObservationTracking {
                        _ = self.model.content
                        _ = self.model.layout
                        _ = self.replaced()
                    } onChange: {
                        continuation.yield()
                        continuation.finish()
                    }
                }
                for await _ in stream {}
                guard !Task.isCancelled else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                self.sync()
            }
        }
    }

    func stop() {
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        observationTask?.cancel()
        observationTask = nil
        for host in entries.values {
            host.popover.performClose(nil)
            NSStatusBar.system.removeStatusItem(host.statusItem)
        }
        entries = [:]
        stopWatchingOutsideClicks()
    }

    // A transient popover closes on clicks outside it only while this app is active, and a menu
    // bar app often is not: the system may refuse `NSApp.activate()`, and another app can take
    // over without this app ever resigning. So while a popover is open, a click anywhere in
    // another app (or the menu bar) closes it too. Global mouse monitors need no permission.
    func popoverWillShow(_ notification: Notification) {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closeAllPopovers() }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if !entries.values.contains(where: { $0.popover.isShown }) {
            stopWatchingOutsideClicks()
        }
    }

    private func closeAllPopovers() {
        for host in entries.values where host.popover.isShown {
            host.popover.performClose(nil)
        }
    }

    private func stopWatchingOutsideClicks() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
    }

    func sync() {
        let content = model.content
        let items = content.layout.items.filter { !replaced().contains($0.id) }
        let validIDs = Set(items.map(\.id))

        // Remove status items that were deleted from the layout.
        for id in Array(entries.keys) where !validIDs.contains(id) {
            if let host = entries.removeValue(forKey: id) {
                host.popover.performClose(nil)
                NSStatusBar.system.removeStatusItem(host.statusItem)
            }
        }

        // Create or update each menu bar item.
        for entry in items {
            let host = entries[entry.id] ?? makeHost(for: entry.id)
            entries[entry.id] = host
            update(host: host, entry: entry, content: content)
        }
    }

    private func makeHost(for entryID: String) -> ItemHost {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let host = ItemHost(id: entryID, statusItem: statusItem, popover: popover)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.identifier = NSUserInterfaceItemIdentifier(entryID)
        }
        return host
    }

    private func update(host: ItemHost, entry: MenuBarEntry, content: MenuContent) {
        guard let button = host.statusItem.button else { return }
        let isDark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0

        if let image = MenuBarLabel.renderImage(blocks: entry.menuBar, content: content, colorScheme: isDark ? .dark : .light, scale: scale) {
            button.image = image
            button.imagePosition = .imageOnly
            button.toolTip = "\(entry.name): \(MenuBarStrip.summary(blocks: entry.menuBar, content: content))"
        } else {
            let symbol = NSImage(systemSymbolName: "gauge.with.dots.needle.33percent", accessibilityDescription: entry.name)
            symbol?.isTemplate = true
            button.image = symbol
            button.imagePosition = .imageOnly
            button.toolTip = entry.name
        }

        if host.popover.isShown {
            host.hostingController?.rootView = makePopoverView(entry: entry, content: content, button: button)
        }
    }

    /// Opens or closes the first item's menu, for the shortcut that works in any app.
    /// Gives its id when a program stands in for that item, which then has the menu.
    func toggleFirstMenu() -> String? {
        guard let first = model.layout.items.first else { return nil }
        guard let button = entries[first.id]?.statusItem.button else { return first.id }
        togglePopover(button)
        return nil
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { showActions(of: sender) } else { togglePopover(sender) }
    }

    /// The right click menu of an item: what its own menu's footer does, and editing the item.
    private func showActions(of button: NSStatusBarButton) {
        guard let id = button.identifier?.rawValue, let host = entries[id] else { return }
        closeAllPopovers()
        let menu = MenuBarItemMenu.make(
            "Edit this item", symbol: "slider.horizontal.3", own: { [weak self] in self?.openStudioWindow(.menuItem(id)) },
            openStudio: { [weak self] in self?.openStudioWindow(nil) },
            refresh: { [weak self] in self?.model.refresh() },
            quit: { NSApp.terminate(nil) }
        )
        // Set for this one click only: an item that has a menu opens it on every click.
        host.statusItem.menu = menu
        button.performClick(nil)
        host.statusItem.menu = nil
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        guard let id = sender.identifier?.rawValue,
              let host = entries[id],
              let entry = model.layout.items.first(where: { $0.id == id }) else { return }

        if host.popover.isShown {
            host.popover.performClose(sender)
            return
        }

        // Close any other open menu bar popover first.
        closeAllPopovers()

        let view = makePopoverView(entry: entry, content: model.content, button: sender)
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = .preferredContentSize
        host.hostingController = controller
        host.popover.contentViewController = controller
        host.popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        NSApp.activate()
        // Opened by a shortcut from another app, the menu needs the keyboard as well.
        controller.view.window?.makeKey()
    }

    private func maxPopoverHeight(for button: NSStatusBarButton?) -> CGFloat {
        let screen = button?.window?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame.height ?? 720
        return max(320, visible - 36)
    }

    private func makePopoverView(entry: MenuBarEntry, content: MenuContent, button: NSStatusBarButton?) -> AnyView {
        AnyView(
            MenuView(content: content, entry: entry, maxHeight: maxPopoverHeight(for: button), openStudio: { [weak self] box in
                guard let self else { return }
                self.closeAllPopovers()
                self.openStudioWindow(box)
            }, close: { [weak self] in self?.closeAllPopovers() }, refresh: { [weak self] in self?.model.refresh() })
        )
    }

    private final class ItemHost {
        let id: String
        let statusItem: NSStatusItem
        let popover: NSPopover
        var hostingController: NSHostingController<AnyView>?

        init(id: String, statusItem: NSStatusItem, popover: NSPopover) {
            self.id = id
            self.statusItem = statusItem
            self.popover = popover
        }
    }
}
