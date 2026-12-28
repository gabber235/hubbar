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

    /// Launched with `--look`, the app opens its window at once with fixed sample data on a pinned
    /// clock and locale, so the look check can record the real window without anyone's accounts. It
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
        // Only opened from a menu. On its own SwiftUI opens it at every login, where it goes on drawing
        // behind everything else.
        .defaultLaunchBehavior(.suppressed)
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
    /// How `hubbarctl` reaches this app.
    private var line: DeskLine?

    func configure(model: AppModel, replies: SharedReplies, isLookMode: Bool) {
        self.model = model
        self.replies = replies
        self.isLookMode = isLookMode
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let model else { return }
        if isLookMode {
            NSApp.setActivationPolicy(.accessory)
            studioWindow = LookWindow.open(model: model)
            return
        }
        model.tell = { AlertNotifier.tell($0) }
        let connections = Connections(replies: replies, own: model.ownSources)
        let actions = Actions(own: .init(
            copy: { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) },
            open: { NSWorkspace.shared.open($0) }
        ))
        guard let desk = model.desk(connections: connections, actions: actions) else { return }
        let host = ProgramHost(outside: Outside(
            connections: connections,
            actions: actions,
            tell: { AlertNotifier.tell("program.\($0).\($1.name)", title: $1.title, body: $1.body) }
        ))
        let looking = ProgramsWindow(host: host, desk: desk)
        desk.tell = { AlertNotifier.tell("connections", title: $0, body: $1) }
        AlertNotifier.opened = { if $0 == "connections" { looking.showConnections() } }
        do { line = try DeskLine { [weak desk] request in await desk?.answer(request) ?? DeskAnswer() } } catch { NSLog("hubbarctl can't reach this app: \(error)") }
        Task { await desk.look() }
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

    func applicationWillTerminate(_ notification: Notification) {
        programs?.stop()
        line?.stop()
    }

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
        window.ignoresMouseEvents = true
        window.center()
        window.orderBack(nil)
        return window
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    /// Far outside, so nothing under the person's pointer lights up in the picture.
    override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: -10_000, y: -10_000) }
    override func noResponder(for eventSelector: Selector) {}
}
