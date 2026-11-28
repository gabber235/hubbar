import Foundation

/// Fills the history from before Usage Keeper started with this machine's Claude Code and Codex
/// logs, once.
///
/// Requests from after Usage Keeper's first record went through the hub and are already in the
/// history with their account, so only older ones are imported. That cutoff needs Usage Keeper
/// synced first; until then the import waits.
public struct LocalLogImport: Sendable {
    public var claudeCodeRoot: URL
    public var codexRoot: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        claudeCodeRoot = home.appending(path: ".claude/projects")
        codexRoot = home.appending(path: ".codex/sessions")
    }

    static let doneKey = "localLogsImported"

    /// Imports once; returns how many events were added, or nil when it already ran or must wait.
    @discardableResult
    public func runIfNeeded(into store: HistoryStore) throws -> Int? {
        guard try store.meta(Self.doneKey) == nil,
              let cutoff = try store.span(of: UsageKeeperClient.source)?.lowerBound
        else { return nil }
        var added = 0
        for file in Self.logs(under: claudeCodeRoot) {
            added += try store.insert(Self.read(file, LocalLogs.claudeCode).filter { $0.timestamp < cutoff })
        }
        for file in Self.logs(under: codexRoot) {
            let session = file.deletingPathExtension().lastPathComponent
            added += try store.insert(Self.read(file) { LocalLogs.codex($0, session: session) }.filter { $0.timestamp < cutoff })
        }
        try store.setMeta(Self.doneKey, ISO8601DateFormatter().string(from: cutoff))
        return added
    }

    private static func read(_ file: URL, _ parse: (Data) -> [UsageEvent]) -> [UsageEvent] {
        // A log that vanished or cannot be read is skipped; the rest of the history still counts.
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped) else { return [] }
        return parse(data)
    }

    private static func logs(under root: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "jsonl" }
    }
}
