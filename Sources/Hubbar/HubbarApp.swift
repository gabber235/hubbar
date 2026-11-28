import HubbarCore
import HubbarUI
import SwiftUI

@main
struct HubbarApp: App {
    @State private var model: AppModel

    init() {
        let model = AppModel()
        model.start()
        _model = State(initialValue: model)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(content: model.content)
        } label: {
            MenuBarLabel(content: model.content)
        }
        .menuBarExtraStyle(.window)

        // A plain window rather than a Settings scene: a Settings window centers its toolbar under
        // the title, the way preference panes with tabs look, and this window is an editor.
        Window("hubbar", id: MenuView.settingsWindow) {
            SettingsView(model: model)
        }
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
    }
}
