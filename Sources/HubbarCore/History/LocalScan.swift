import CryptoKit
import Foundation

extension EvidenceStore {
    /// Only changed files in the local Codex sessions tree. Do not retain
    /// paths or message contents. An unreadable subtree is a gap, not idle time.
    func scanCodex(in root: URL, since: Date, clock: AppClock) throws {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        var failed = false
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles], errorHandler: { _, _ in failed = true; return false }) else {
            throw CocoaError(.fileReadUnknown)
        }
        for case let file as URL in walker where file.pathExtension == "jsonl" {
            try Task.checkCancellation()
            let values = try file.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let modified = values.contentModificationDate, modified >= since.addingTimeInterval(-1) else { continue }
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            guard let inode = attributes[.systemFileNumber] as? NSNumber else { throw CocoaError(.fileReadUnknown) }
            let stream = Self.identifier(file.path)
            let identity = Self.identifier("\(stream):\(inode)")
            let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
            try ingest(bytes, stream: stream, identity: identity, client: .codex(session: stream.uuidString), arrived: clock.now(), keepingSince: clock.now().addingTimeInterval(-EvidenceStore.retention))
        }
        if failed { throw CocoaError(.fileReadUnknown) }
    }

    private static func identifier(_ value: String) -> UUID {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
