import CryptoKit
import Foundation
import HubbarProgram

public struct StoreProblem: Error, CustomStringConvertible, LocalizedError {
    public let description: String
    public var errorDescription: String? { description }
    init(_ description: String) { self.description = description }
}

/// The person's programs, one file each in `~/.config/hubbar/programs`, so changing one never touches
/// another. Their own libraries are in `lib` beside them. What every change replaced is kept apart,
/// to go back to.
public struct ProgramStore: Sendable {
    public let folder: URL
    /// Holds each program's recording and what its changes replaced.
    public let data: URL

    public init(folder: URL = Self.home.appending(path: ".config/hubbar/programs"), data: URL = Self.home.appending(path: "Library/Application Support/hubbar/programs")) {
        self.folder = folder
        self.data = data
    }

    public static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    // MARK: Reading

    public func names() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "hub" && Self.isName($0.deletingPathExtension().lastPathComponent) }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    /// Differs when a program or library was written, came or went. Far cheaper to ask than reading them.
    func stamp() -> [String: Date] {
        [folder, folder.appending(path: "lib")].reduce(into: [:]) { stamp, folder in
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                stamp[file.path] = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            }
        }
    }

    public func file(_ name: String) -> URL { folder.appending(path: "\(name).hub") }

    /// The program's text as it is now, or nil when there is none.
    public func text(_ name: String) throws -> String? {
        guard Self.isName(name) else { throw StoreProblem("\"\(name)\" is no name for a program. Use letters, numbers and -") }
        let file = file(name)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try String(contentsOf: file, encoding: .utf8)
    }

    public func program(_ name: String) throws -> ProgramText {
        guard let text = try text(name) else { throw StoreProblem("there is no program \"\(name)\"\(names().isEmpty ? "" : ". There is: \(names().joined(separator: " "))")") }
        return try Self.program(text, named: name, libraries: folder.appending(path: "lib"))
    }

    /// A text with the libraries it uses, taken from `folder`. A library is a name, never a path.
    public static func program(_ text: String, named name: String, libraries folder: URL) throws -> ProgramText {
        var libraries: [String: String] = [:], wanted = try ProgramText.wanted(by: text, named: name + ".hub")
        while let library = wanted.popLast() {
            let file = folder.appending(path: "\(library).hub")
            // One that is not there is told where it is used, when the program is built.
            guard isName(library), libraries[library] == nil, FileManager.default.fileExists(atPath: file.path) else { continue }
            let shared: String
            do { shared = try String(contentsOf: file, encoding: .utf8) } catch { throw StoreProblem("the library \"\(library)\" can't be read: \(error.localizedDescription)") }
            libraries[library] = shared
            wanted += try ProgramText.wanted(by: shared, named: library + ".hub")
        }
        return ProgramText(name: name, text: text, libraries: libraries)
    }

    /// Tells one text from another, to notice a change made by someone else in the meantime.
    public static func version(_ text: String) -> String {
        String(SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined().prefix(10))
    }

    static func isName(_ name: String) -> Bool { !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }

    // MARK: Changing

    private struct Change: Codable {
        /// Nil when the program was new.
        let before: String?
        let after: String
    }

    /// Puts `text` in place of the program, which must still be at version `base`: whoever changed it
    /// since would otherwise lose their work. A new program has no base.
    public func apply(_ text: String, to name: String, base: String?) throws {
        try locked {
            let now = try self.text(name)
            guard now.map(Self.version) == base else {
                throw StoreProblem(now.map { "\"\(name)\" is at version \(Self.version($0))\(base.map { ", not \($0): it changed since you read it" } ?? " already"). Read it again with get, and give --base" } ?? "there is no \"\(name)\" to change")
            }
            guard now != text else { throw StoreProblem("this is what \"\(name)\" already says") }
            let changes = data.appending(path: "\(name)/changes")
            try Self.makePrivate(changes)
            let number = (try changeFiles(name).last.flatMap { Int($0.deletingPathExtension().lastPathComponent) } ?? 0) + 1
            let change = changes.appending(path: String(format: "%06d.json", number))
            try JSONEncoder().encode(Change(before: now, after: text)).write(to: change, options: .atomic)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file(name).resolvingSymlinksInPath(), options: .atomic)
            } catch {
                try? FileManager.default.removeItem(at: change)
                throw error
            }
        }
    }

    /// Takes the last applied change back, and gives the text that is there now, or nil when the
    /// program is gone again. Refuses when the file was changed another way since.
    public func undo(_ name: String) throws -> String? {
        try locked {
            guard let last = try changeFiles(name).last else { throw StoreProblem("nothing was applied to \"\(name)\" that can be taken back") }
            let change = try JSONDecoder().decode(Change.self, from: Data(contentsOf: last))
            guard try text(name) == change.after else { throw StoreProblem("\"\(name)\" was changed by hand since it was last applied, and undoing would lose that. Apply it first, or change it back by hand") }
            let file = file(name).resolvingSymlinksInPath()
            if let before = change.before { try Data(before.utf8).write(to: file, options: .atomic) } else { try FileManager.default.removeItem(at: file) }
            // Kept under another name, so an undo by mistake loses nothing either.
            let undone = last.deletingPathExtension().appendingPathExtension("undone")
            try? FileManager.default.removeItem(at: undone)
            try FileManager.default.moveItem(at: last, to: undone)
            return change.before
        }
    }

    private func changeFiles(_ name: String) throws -> [URL] {
        let folder = data.appending(path: "\(name)/changes")
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Keeps two changes, also from two processes, from happening through each other.
    private func locked<Result>(_ work: () throws -> Result) throws -> Result {
        try Self.makePrivate(data)
        let lock = open(data.appending(path: "lock").path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw StoreProblem("can't lock \(data.path)") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw StoreProblem("can't lock \(data.path)") }
        return try work()
    }

    static func makePrivate(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    // MARK: Taking the studio's place

    private var insteadFile: URL { folder.appending(path: "instead.json") }

    /// The studio's items that a program stands in for, by item id. The layout keeps those items, so
    /// taking an entry out of this file brings one back.
    public func instead() throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: insteadFile.path) else { return [:] }
        do { return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: insteadFile)) } catch { throw StoreProblem("\(insteadFile.path) can't be read. Mend it first: it says which programs stand in for items of the studio") }
    }

    /// Lets a program stand in for an item, or the item show itself again when that is nil.
    public func setInstead(_ program: String?, of item: String) throws {
        try locked {
            var all = try instead()
            all[item] = program
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try encoder.encode(all).write(to: insteadFile.resolvingSymlinksInPath(), options: .atomic)
        }
    }

    // MARK: Recordings

    public func recorder(_ name: String) -> Recorder { Recorder(folder: data.appending(path: name)) }
}
