import HubbarCore
import SwiftUI

/// Where the hub is and the key that opens its management API.
struct SettingsView: View {
    let model: AppModel
    @State private var url = ""
    @State private var key = ""
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Hub address", text: $url, prompt: Text("https://cliproxy.example.net"))
            SecureField("Management key", text: $key, prompt: Text("Leave empty to keep the stored key"))
            if let error {
                Text(error).foregroundStyle(.red).font(.caption)
            }
            HStack {
                Spacer()
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .onAppear { url = model.hubURL?.absoluteString ?? "" }
    }

    private func save() {
        guard let parsed = URL(string: url.trimmingCharacters(in: .whitespaces)), parsed.scheme?.hasPrefix("http") == true else {
            error = "Enter the hub's full address, starting with https://"
            return
        }
        do {
            try model.save(hubURL: parsed, managementKey: key)
            key = ""
            error = nil
        } catch {
            self.error = String(describing: error)
        }
    }
}
