import HubbarCore
import HubbarUI
import SwiftUI

/// The settings window: the layout editor, the pools' names, and where the services are.
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        // The window is the layout editor. Pools are renamed from the blocks that show them, and
        // the connection opens as a sheet.
        VStack(spacing: 0) {
            ForEach([model.layoutProblem, model.poolProblem].compactMap(\.self), id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(8)
            }
            LayoutEditor(layout: $model.layout, content: model.content) { pool, name, short in
                model.rename(pool, name: name, short: short)
            }
        }
        .navigationTitle("hubbar")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Connection", systemImage: "network") { model.showingConnection = true }
                    .help("The hub and Usage Keeper addresses and keys")
            }
        }
        .sheet(isPresented: $model.showingConnection) {
            ConnectionSettings(model: model)
        }
        .frame(minWidth: 1000, minHeight: 700)
    }
}

/// Where the hub and Usage Keeper are, and the secrets that open them.
struct ConnectionSettings: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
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
            if let history = model.history {
                SyncStatusSection(status: history.status, localProblem: history.storeProblem, syncNow: history.syncNow)
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.caption)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
            }
        }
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
            dismiss()
        } catch {
            self.error = String(describing: error)
        }
    }

    private static func address(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }
}
