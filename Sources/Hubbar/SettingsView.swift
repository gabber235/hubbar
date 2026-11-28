import HubbarCore
import HubbarUI
import SwiftUI

/// The settings window: the layout editor, the pools' names, and where the services are.
struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var page: Page? = .layout

    enum Page: String, CaseIterable, Identifiable {
        case layout = "Layout", pools = "Pools", connection = "Connection"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .layout: "rectangle.3.group"
            case .pools: "square.stack.3d.up"
            case .connection: "network"
            }
        }
    }

    var body: some View {
        // A sidebar, the way System Settings does it, since the layout editor needs a large window
        // that a row of toolbar tabs looks lost in.
        NavigationSplitView {
            List(Page.allCases, selection: $page) { page in
                Label(page.rawValue, systemImage: page.symbol)
            }
            .navigationSplitViewColumnWidth(170)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch page ?? .layout {
                case .layout:
                    VStack(spacing: 0) {
                        if let problem = model.layoutProblem {
                            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(8)
                        }
                        LayoutEditor(layout: $model.layout, content: model.content)
                    }
                case .pools:
                    VStack(spacing: 0) {
                        if let problem = model.poolProblem {
                            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(8)
                        }
                        PoolNamesEditor(pools: model.pools) { pool, name, short in
                            model.rename(pool, name: name, short: short)
                        }
                    }
                case .connection:
                    ConnectionSettings(model: model)
                }
            }
            .navigationTitle((page ?? .layout).rawValue)
        }
        .frame(minWidth: 1180, minHeight: 720)
    }
}

/// Where the hub and Usage Keeper are, and the secrets that open them.
struct ConnectionSettings: View {
    let model: AppModel
    @State private var url = ""
    @State private var key = ""
    @State private var keeperURL = ""
    @State private var keeperPassword = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section("Hub") {
                TextField("Address", text: $url, prompt: Text("https://cliproxy.example.net"))
                SecureField("Management key", text: $key, prompt: Text("Leave empty to keep the stored key"))
            }
            Section("Usage Keeper") {
                TextField("Address", text: $keeperURL, prompt: Text("https://usage.example.net"))
                SecureField("Password", text: $keeperPassword, prompt: Text("Leave empty to keep the stored password"))
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.caption)
            }
            HStack {
                Spacer()
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            url = model.hubURL?.absoluteString ?? ""
            keeperURL = model.usageKeeperURL?.absoluteString ?? ""
        }
    }

    private func save() {
        guard let parsed = Self.address(url) else {
            error = "Enter the hub's full address, starting with https://"
            return
        }
        let keeper = keeperURL.trimmingCharacters(in: .whitespaces)
        let parsedKeeper = Self.address(keeper)
        guard keeper.isEmpty || parsedKeeper != nil else {
            error = "Enter Usage Keeper's full address, starting with https://, or leave it empty"
            return
        }
        do {
            try model.save(hubURL: parsed, managementKey: key, usageKeeperURL: parsedKeeper, usageKeeperPassword: keeperPassword)
            key = ""
            keeperPassword = ""
            error = nil
        } catch {
            self.error = String(describing: error)
        }
    }

    private static func address(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }
}
