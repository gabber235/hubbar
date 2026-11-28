import HubbarCore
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
            MenuView(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model)
        }
    }
}

/// The text in the menu bar: the busy account's short name and its main window's use.
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        if let account = model.busyAccount {
            let window = model.quotas[account.id].flatMap(mainWindow)
            Text(window.map { "\(account.shortName) \(Int($0.usedPercent))%" } ?? account.shortName)
                .monospacedDigit()
        } else {
            Image(systemName: "gauge.with.dots.needle.33percent")
        }
    }
}

/// The window a quick glance should show: the weekly one, else the longest.
func mainWindow(_ windows: [QuotaWindow]) -> QuotaWindow? {
    windows.first { $0.length == .weekly } ?? windows.max { $0.length.duration < $1.length.duration }
}

extension Account {
    /// The part of the label before "@", capped so the menu bar stays narrow.
    var shortName: String {
        String((label.split(separator: "@").first.map(String.init) ?? label).prefix(10))
    }
}
