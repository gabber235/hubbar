import HubbarCore
import HubbarSample
import HubbarUI
import SwiftUI

@main
struct HubbarApp: App {
    @State private var model: AppModel

    /// Launched with `--look`, the app opens its window at once with fixed sample data on a pinned
    /// clock and locale, so the look check can record the real window without anyone's accounts.
    private static let look = CommandLine.arguments.contains("--look")

    init() {
        let model = AppModel(sample: Self.look ? Sample.live : nil)
        model.start()
        _model = State(initialValue: model)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(content: model.content) { model.showingConnection = true }
        } label: {
            MenuBarLabel(content: model.content)
        }
        .menuBarExtraStyle(.window)

        // A plain window rather than a Settings scene: a Settings window centers its toolbar under
        // the title, the way preference panes with tabs look, and this window is an editor.
        Window("hubbar", id: MenuView.settingsWindow) {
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
