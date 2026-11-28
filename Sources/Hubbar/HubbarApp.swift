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

        Settings {
            SettingsView(model: model)
        }
    }
}
