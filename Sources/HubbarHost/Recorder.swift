import Foundation
import HubbarProgram
import Synchronization

/// Writes down everything that happens to a program, so it can be explained, replayed and tried with
/// a changed program later. It goes on through changes and restarts, so there is one past to try them
/// on. Holds what connections replied, so only its owner can read it. At most two files of about
/// `largest` bytes: the current one, and the one before it.
///
/// There is one for each program that runs, whatever its text: two would write through each other.
public final class Recorder: Sendable {
    /// Ticks wait in memory this long, so a program that looks at the time each second doesn't write
    /// to the disk each second. A crash costs those ticks, and a replay of what is written is whole.
    static let longestWait = 10.0
    /// What the program remembers is written down again this often, so that going on, explaining and
    /// trying a change start near the end instead of at the beginning, whatever the length.
    static let longestSection = 3600.0
    /// As much of the past as a person waits for. More is only read when asked for.
    public static let enoughMoments = 20_000

    public let file: URL
    private let earlier: URL
    private let largest: Int

    private struct Writing {
        /// The program whose moments the end of the file holds. Nil when nothing can be added to it.
        var program: ProgramText?
        /// When what it remembered was last written down.
        var began: Double?
        var waiting = Data()
        var since: Double?
        var size = 0
    }

    private let writing = Mutex(Writing())

    init(folder: URL, largest: Int = 8 << 20) {
        file = folder.appending(path: "recording.jsonl")
        earlier = folder.appending(path: "recording.earlier.jsonl")
        self.largest = largest
    }

    // MARK: Reading

    /// The last stretch, complete by itself: from where what the program held was last written down.
    /// Nil when nothing is recorded.
    public func recording() throws -> Recording? { try sections(of: file, moments: 1, seconds: 0).last }

    /// The end of all that is recorded, the oldest first, in stretches that are each complete by
    /// themselves: the last one, and those before it until together they cover so many moments or so
    /// much time.
    public func history(moments: Int = enoughMoments, seconds: Double = .infinity) throws -> [Recording] {
        let found = try sections(of: file, moments: moments, seconds: seconds)
        let count = found.reduce(0) { $0 + $1.moments.count }, length = Self.length(found)
        guard count < moments, length < seconds else { return found }
        // One that another version wrote says nothing about whether the current one can be read.
        let before = (try? sections(of: earlier, moments: moments - count, seconds: seconds - length)) ?? []
        return before + found
    }

    private static func length(_ sections: [Recording]) -> Double {
        guard let first = sections.first?.moments.first, let last = sections.last(where: { !$0.moments.isEmpty })?.moments.last else { return 0 }
        return last.at - first.at
    }

    /// Reads the file from its end, a stretch at a time, so a long one costs no more than a short one.
    private func sections(of file: URL, moments: Int, seconds: Double) throws -> [Recording] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        var found: [Recording] = [], end = data.endIndex, count = 0
        while end > data.startIndex, found.isEmpty || (count < moments && Self.length(found) < seconds) {
            let start = data[..<end].lastRange(of: Data("\n{\"program\"".utf8)).map { $0.lowerBound + 1 } ?? data.startIndex
            let read = try Recording.sections(String(decoding: data[start ..< end], as: UTF8.self))
            found = read + found
            count += read.reduce(0) { $0 + $1.moments.count }
            end = start
        }
        return found
    }

    // MARK: Writing

    /// Goes on where the last run ended, and gives what the program held then, worked out from its
    /// recording. One that can't be read costs that memory, and a new file is begun.
    func resume() -> RuntimeState {
        guard let last = try? recording(), let start = last.start else { return RuntimeState() }
        guard let graph = try? start.program.compile(), let end = try? Simulation.end(of: last, graph), let size = try? endWithWholeLine() else { return start.state }
        writing.withLock { $0 = Writing(program: start.program, began: start.state.at ?? last.moments.first?.at, size: size) }
        return end
    }

    /// Drops a line that was cut off, so the next one doesn't go on in it. Gives the size.
    private func endWithWholeLine() throws -> Int {
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        let whole = (try handle.readToEnd() ?? Data()).lastIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? 0
        try handle.truncate(atOffset: UInt64(whole))
        return whole
    }

    /// Adds a moment of `program`, which held `state` before it. At once when `now`, or when others
    /// waited long enough for it.
    func add(_ moment: Moment, of program: ProgramText, after state: @autoclosure () -> RuntimeState, now: Bool) throws {
        try writing.withLock { writing in
            do {
                if writing.program != program || writing.size >= largest || moment.at - (writing.began ?? moment.at) >= Self.longestSection {
                    try begin(Recording.Start(program: program, state: state()), &writing)
                    writing.began = moment.at
                }
                let line = try Recording.line(moment)
                writing.waiting += line
                writing.size += line.count
                let since = writing.since ?? moment.at
                writing.since = since
                if now || moment.at - since >= Self.longestWait { try flush(&writing) }
            } catch {
                // A gap would make a replay lie, so the next moment starts anew.
                writing = Writing()
                throw error
            }
        }
    }

    /// Writes what the program is and holds now: after what the one before it did, or in a new file
    /// when that is full, or not to go on in.
    private func begin(_ start: Recording.Start, _ writing: inout Writing) throws {
        try flush(&writing)
        let line = try Recording.line(start)
        if writing.program != nil, writing.size < largest {
            writing.waiting = line
            writing.size += line.count
            try flush(&writing)
        } else {
            try ProgramStore.makePrivate(file.deletingLastPathComponent())
            if FileManager.default.fileExists(atPath: file.path) {
                try? FileManager.default.removeItem(at: earlier)
                try FileManager.default.moveItem(at: file, to: earlier)
            }
            guard FileManager.default.createFile(atPath: file.path, contents: line, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            writing.size = line.count
        }
        writing.program = start.program
    }

    func flush() throws { try writing.withLock { try flush(&$0) } }

    private func flush(_ writing: inout Writing) throws {
        guard !writing.waiting.isEmpty else { return }
        defer { (writing.waiting, writing.since) = (Data(), nil) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: writing.waiting)
    }
}
