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
        let model = AppModel(sample: Self.look ? Sample.live : nil)
        model.start()
        _model = State(initialValue: model)
        HubbarAppDelegate.pendingModel = model
        HubbarAppDelegate.isLookMode = Self.look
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
    static var pendingModel: AppModel?
    static var isLookMode = false
    private var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.isLookMode {
            NSApp.activate()
            return
        }
        guard let model = Self.pendingModel else { return }
        let controller = StatusBarController(model: model) {
            NSApp.activate()
            for window in NSApp.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
            }
        }
        controller.start()
        statusBar = controller
    }
}
