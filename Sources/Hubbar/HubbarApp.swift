import AppKit
import HubbarCore
import HubbarHost
import HubbarUI

@main
@MainActor
enum HubbarApp {
    static func main() {
        let app = NSApplication.shared, delegate = HubbarAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class HubbarAppDelegate: NSObject, NSApplicationDelegate {
    private var engine: HubbarEngine?
    private var hotKeys: HotKeys?
    private var programs: ProgramItems?
    private var window: ProgramsWindow?
    /// How `hubbarctl` reaches this app.
    private var line: DeskLine?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make()
        // Launched with `--look`, the app only opens its window, with sample data, so the look check can
        // record it without anyone's accounts.
        if CommandLine.arguments.contains("--look") {
            NSApp.setActivationPolicy(.accessory)
            do { try LookWindow.open() } catch { fatalError("The sample does not work: \(error)") }
            return
        }
        let replies = SharedReplies(), engine = HubbarEngine(.live(transport: replies.always))
        self.engine = engine
        engine.tell = { AlertNotifier.tell($0) }
        engine.start()
        let store = ProgramStore()
        do { try store.startWithExamples() } catch { NSLog("The first programs could not be written: \(error)") }
        let connections = Connections(replies: replies, own: OwnSources(engine))
        let actions = Actions(own: .init(
            copy: { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) },
            open: { NSWorkspace.shared.open($0) }
        ))
        let desk = ConnectionDesk(engine: engine, connections: connections, actions: actions)
        let host = ProgramHost(store: store, outside: Outside(
            connections: connections,
            actions: actions,
            tell: { AlertNotifier.tell("program.\($0).\($1.name)", title: $1.title, body: $1.body) }
        ))
        let hotKeys = HotKeys { [weak self] action in
            switch action {
            case .menu: self?.programs?.toggleFirst()
            case .window: self?.window?.show()
            case .refresh: self?.programs?.readAll()
            }
        }
        self.hotKeys = hotKeys
        let window = ProgramsWindow(host: host, desk: desk, shortcuts: AnywhereShortcuts(hotKeys), store: store)
        self.window = window
        desk.tell = { AlertNotifier.tell("connections", title: $0, body: $1) }
        AlertNotifier.opened = { if $0 == "connections" { window.showConnections() } }
        do { line = try DeskLine { [weak desk] request in await desk?.answer(request) ?? DeskAnswer() } } catch { NSLog("hubbarctl can't reach this app: \(error)") }
        Task { await desk.look() }
        let programs = ProgramItems(host: host, lookInto: { window.show($0) }, refresh: { engine.refresh() })
        programs.start()
        self.programs = programs
    }

    /// Opening the app again is the way in when it has no menu bar item to click.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window?.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        programs?.stop()
        line?.stop()
    }

    /// The app lives in the menu bar, so closing its window must not quit it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
