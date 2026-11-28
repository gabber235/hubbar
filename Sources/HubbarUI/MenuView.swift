import AppKit
import HubbarCore
import SwiftUI

/// The menu: the layout's menu blocks, with what is wrong (if anything) above and the app's own
/// controls below.
public struct MenuView: View {
    let content: MenuContent

    public init(content: MenuContent) {
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                switch content.connection {
                case .notConfigured:
                    Text("Set the hub address and management key in Settings.")
                        .foregroundStyle(.secondary)
                case .connecting where content.accounts.isEmpty:
                    ProgressView().frame(maxWidth: .infinity)
                case let .failed(message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.tight)
                default:
                    EmptyView()
                }
                if let problem = content.historyProblem {
                    Label(problem, systemImage: "clock.badge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(Palette.tight)
                }
            }

            if !content.accounts.isEmpty {
                BlockStack(blocks: content.layout.menu, content: content)
            }

            Divider().padding(.top, 14).padding(.bottom, 8)
            HStack {
                SettingsLink { Text("Settings…") }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(width: 320)
    }
}
