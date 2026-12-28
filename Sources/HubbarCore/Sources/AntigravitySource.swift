import Foundation

/// The local Antigravity CLI: each of its model groups is an account with quotas.
public actor AntigravitySource: SourceAdapter {
    public static let declaration = SourceDeclaration(
        kind: .antigravity,
        defaultName: { _ in "Antigravity" },
        title: { _ in "Antigravity" },
        server: "the Antigravity CLI",
        settings: [
            .init(key: "cliPath", label: "agy CLI path", input: .path),
            .init(key: "pollSeconds", label: "Poll interval seconds", input: .seconds),
        ],
        secrets: [],
        pace: .init(standard: 120, fastest: 30)
    )

    private let cli: AntigravityCLI
    /// The last quotas read, so a rise since then tells which group is in use.
    private var quotas: [AccountID: [QuotaWindow]] = [:]

    public init(source: SourceConfig, secrets: [String: String], access: SourceAccess) {
        cli = AntigravityCLI(sourceID: source.id, executablePath: source.cliPath, run: access.runCommand)
    }

    public func read(now: Date) async throws -> SourceSnapshot {
        let snapshot = try await cli.poll(now: now, previousQuotas: quotas)
        quotas = snapshot.quotas
        return snapshot
    }

    public static func connectedWords(_ snapshot: SourceSnapshot) -> String {
        "Found the CLI. \(snapshot.accounts.count.counted("account"))."
    }
}
