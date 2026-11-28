import AppKit
import HubbarCore
import SwiftUI

/// The menu bar item: the layout's menu bar blocks as one line of text, or a gauge while there is
/// nothing to say yet.
public struct MenuBarLabel: View {
    let content: MenuContent

    public init(content: MenuContent) {
        self.content = content
    }

    public var body: some View {
        let pieces = content.layout.menuBar.compactMap { MenuBarText.text($0, content) }
        if let first = pieces.first {
            pieces.dropFirst().reduce(first) { Text("\($0) \($1)") }
                .monospacedDigit()
        } else {
            Image(systemName: "gauge.with.dots.needle.33percent")
        }
    }
}

/// The menu: the layout's menu blocks, with what is wrong (if anything) above and the app's own
/// controls below.
public struct MenuView: View {
    let content: MenuContent

    public init(content: MenuContent) {
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch content.connection {
            case .notConfigured:
                Text("Set the hub address and management key in Settings.")
                    .foregroundStyle(.secondary)
            case .connecting where content.accounts.isEmpty:
                ProgressView().frame(maxWidth: .infinity)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            default:
                EmptyView()
            }
            if let problem = content.historyProblem {
                Label(problem, systemImage: "clock.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if !content.accounts.isEmpty {
                ForEach(content.layout.menu) { block in
                    BlockView(block: block, content: content)
                }
            }

            Divider()
            HStack {
                SettingsLink { Text("Settings…") }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 320)
    }
}
