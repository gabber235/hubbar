import AppKit
import HubbarCore
import HubbarHost
import HubbarSample
import HubbarUI
import SwiftUI

@main
struct HubbarApp: App {
    @NSApplicationDelegateAdaptor(HubbarAppDelegate.self) private var delegate
    @State private var model: AppModel

    /// Launched with `--look FILE`, the app draws its own window into that picture and quits. It has
    /// fixed sample data on a pinned clock and locale, so the picture holds no one's accounts. It
    /// opens behind every other window and never takes focus, so it can run while someone works.
    private static let look = CommandLine.arguments.contains("--look")

    init() {
        let replies = SharedReplies()
        let model = Self.look
            ? AppModel(sample: Sample.live, budgets: Sample.budgets)
            : AppModel(engine: HubbarEngine(.live(transport: replies.always)))
        model.start()
        _model = State(initialValue: model)
        delegate.configure(model: model, replies: replies, isLookMode: Self.look)
    }

    var body: some Scene {
        Window("hubbar Studio", id: MenuView.settingsWindow) {
            SettingsView(model: model)
        }
        // The look window is the delegate's own: SwiftUI would bring this one to the front.
        .defaultLaunchBehavior(Self.look ? .suppressed : .automatic)
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class HubbarAppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var isLookMode = false
    private var replies = SharedReplies()
    private var statusBar: StatusBarController?
    private var studioWindow: NSWindow?
    private var hotKeys: HotKeys?
    private var programs: ProgramItems?

    func configure(model: AppModel, replies: SharedReplies, isLookMode: Bool) {
        self.model = model
        self.replies = replies
        self.isLookMode = isLookMode
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let model else { return }
        if isLookMode {
            NSApp.setActivationPolicy(.accessory)
            let window = LookWindow.open(model: model)
            studioWindow = window
            Task { await window.drawAndQuit() }
            return
        }
        model.tell = { AlertNotifier.tell($0) }
        let host = ProgramHost(outside: Outside(
            connections: Connections(replies: replies, own: model.ownSources),
            actions: Actions(own: .init(
                copy: { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) },
                open: { NSWorkspace.shared.open($0) }
            )),
            tell: { AlertNotifier.tell("program.\($0).\($1.name)", title: $1.title, body: $1.body) }
        ))
        let looking = ProgramsWindow(host: host)
        let programs = ProgramItems(host: host, lookInto: { looking.show($0) }, openStudio: { [weak self] in self?.presentStudioWindow() }, refresh: { model.refresh() })
        programs.start()
        self.programs = programs
        let controller = StatusBarController(model: model, replaced: { Set(host.replaced.keys) }) { [weak self] box in
            model.studioBox = box
            self?.presentStudioWindow()
        }
        controller.start()
        statusBar = controller
        let hotKeys = HotKeys { [weak self] action in
            switch action {
            case .menu: if let item = self?.statusBar?.toggleFirstMenu() { programs.toggle(standingInFor: item) }
            case .studio: self?.presentStudioWindow()
            case .refresh: model.refresh()
            }
        }
        self.hotKeys = hotKeys
        model.shortcutsFromAnywhere = AnywhereShortcuts(hotKeys)
    }

    func applicationWillTerminate(_ notification: Notification) { programs?.stop() }

    /// The app lives in the menu bar, so closing the studio must not quit it. SwiftUI otherwise
    /// quits an app whose only scene is a single `Window` once that window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func presentStudioWindow() {
        NSApp.activate()
        if let existing = NSApp.windows.first(where: {
            $0.canBecomeMain && ($0.title == "hubbar Studio" || $0.identifier?.rawValue == MenuView.settingsWindow)
        }) {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        if let studioWindow {
            studioWindow.makeKeyAndOrderFront(nil)
            return
        }
        guard let model else { return }
        let controller = NSHostingController(rootView: SettingsView(model: model))
        let window = NSWindow(contentViewController: controller)
        window.title = "hubbar Studio"
        window.identifier = NSUserInterfaceItemIdentifier(MenuView.settingsWindow)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 1200, height: 800))
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        studioWindow = window
    }
}

/// The studio window of a `--look` launch. It draws as the key window does, yet never is one: it
/// stays behind every other window and leaves the person's keyboard, pointer and focus alone.
private final class LookWindow: NSWindow {
    static func open(model: AppModel) -> LookWindow {
        let window = LookWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)
            .environment(\.locale, Sample.locale)
            .environment(\.timeZone, Sample.utc)
            .environment(\.calendar, Sample.calendar)
            // One size on every machine.
            .frame(width: 1200, height: 800)))
        window.title = "hubbar Studio"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.isReleasedWhenClosed = false
        // One look on every machine, whatever its own setting is.
        window.appearance = NSAppearance(named: .aqua)
        window.ignoresMouseEvents = true
        window.center()
        window.orderBack(nil)
        return window
    }

    /// Draws the whole window, its title bar too, once it had time to lay itself out.
    func drawAndQuit() async {
        do {
            guard let file = CommandLine.arguments.drop(while: { $0 != "--look" }).dropFirst().first else { throw CocoaError(.fileNoSuchFile) }
            try await Task.sleep(for: .seconds(1))
            guard let frame = contentView?.superview, let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { throw CocoaError(.fileWriteUnknown) }
            frame.cacheDisplay(in: frame.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: URL(filePath: file))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("hubbar --look FILE: \(error)\n".utf8))
            exit(1)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    /// Far outside, so nothing under the person's pointer lights up in the picture.
    override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: -10_000, y: -10_000) }
    override func noResponder(for eventSelector: Selector) {}
}
