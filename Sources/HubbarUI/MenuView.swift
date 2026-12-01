import AppKit
import HubbarCore
import SwiftUI

/// The menu: the layout's menu blocks, with what is wrong (if anything) above and the app's own
/// controls below.
public struct MenuView: View {
    let content: MenuContent
    /// Shows the connection settings; a problem in the menu is a button that calls it.
    let openConnection: (() -> Void)?
    @Environment(\.openWindow) private var openWindow

    /// The id of the window that holds the layout editor and the rest of the settings.
    public static let settingsWindow = "settings"
    @Environment(\.dismiss) private var dismiss

    public init(content: MenuContent, openConnection: (() -> Void)? = nil) {
        self.content = content
        self.openConnection = openConnection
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
                    problem(Label(message, systemImage: "exclamationmark.triangle"))
                default:
                    EmptyView()
                }
                if let historyProblem = content.historyProblem {
                    problem(Label(historyProblem, systemImage: "clock.badge.exclamationmark"))
                        .font(.caption)
                }
            }

            if !content.accounts.isEmpty {
                BlockStack(blocks: content.layout.menu, content: content)
                    .hoverPopUpHost(content: content)
            }

            Divider().padding(.top, 14).padding(.bottom, 8)
            HStack {
                Button("Settings…", action: openSettings)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            .buttonStyle(FooterButtonStyle())
            .padding(.horizontal, -8)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(width: 320)
    }

    /// A problem, as a button to the connection settings where it can be looked into.
    @ViewBuilder
    private func problem(_ label: some View) -> some View {
        if let openConnection {
            Button {
                openSettings()
                openConnection()
            } label: {
                HStack(spacing: 4) {
                    label
                    Image(systemName: "chevron.right").imageScale(.small).opacity(0.7)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.tight)
            .help("Open the connection settings")
        } else {
            label.foregroundStyle(Palette.tight)
        }
    }

    private func openSettings() {
        // hubbar has no Dock icon, so it is not the active app while the menu is open, and
        // Settings would open behind the active app's windows. Activating hubbar is not enough on
        // its own: the window opens at its old place in the stack, so it is brought to the front
        // once it is there.
        dismiss()
        NSApplication.shared.activate()
        openWindow(id: Self.settingsWindow)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            for window in NSApplication.shared.windows where window.isVisible && window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}

/// The menu's own controls: quiet until the pointer is on one, then lit like a menu item, so they
/// read as buttons without competing with the numbers above.
private struct FooterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration)
    }

    private struct Label: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(hovering ? .primary : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(configuration.isPressed ? 0.14 : hovering ? 0.08 : 0)))
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .onHover { inside in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { hovering = inside }
                }
        }
    }
}
