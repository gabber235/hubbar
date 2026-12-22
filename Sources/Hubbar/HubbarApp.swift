import AppKit
import HubbarCore
import HubbarSample
import HubbarUI
import SwiftUI

@main
struct HubbarApp: App {
    @NSApplicationDelegateAdaptor(HubbarAppDelegate.self) private var delegate
    @State private var model: AppModel

    /// Launched with `--look`, the app opens its window at once with fixed sample data on a pinned
    /// clock and locale, so the look check can record the real window without anyone's accounts.
    private static let look = CommandLine.arguments.contains("--look")

    init() {
        let model = Self.look
            ? AppModel(sample: Sample.live, budgets: Sample.budgets)
            : AppModel(engine: HubbarEngine(.live()))
        model.start()
        _model = State(initialValue: model)
        delegate.configure(model: model, isLookMode: Self.look)
    }

    var body: some Scene {
        Window("hubbar Studio", id: MenuView.settingsWindow) {
            SettingsView(model: model)
                .environment(\.locale, Self.look ? Sample.locale : .autoupdatingCurrent)
                .environment(\.timeZone, Self.look ? Sample.utc : .autoupdatingCurrent)
                .environment(\.calendar, Self.look ? Sample.calendar : .autoupdatingCurrent)
                // One size on every machine, whatever size the window last had there.
                .frame(width: Self.look ? 1200 : nil, height: Self.look ? 800 : nil)
        }
        .defaultLaunchBehavior(Self.look ? .presented : .automatic)
        .windowToolbarStyle(.unified)
        .windowResizability(Self.look ? .contentSize : .contentMinSize)
    }
}

@MainActor
final class HubbarAppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var isLookMode = false
    private var statusBar: StatusBarController?
    private var studioWindow: NSWindow?

    func configure(model: AppModel, isLookMode: Bool) {
        self.model = model
        self.isLookMode = isLookMode
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isLookMode {
            NSApp.activate()
            return
        }
        guard let model else { return }
        model.tell = { AlertNotifier.tell($0) }
        let controller = StatusBarController(model: model) { [weak self] in
            self?.presentStudioWindow()
        }
        controller.start()
        statusBar = controller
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
