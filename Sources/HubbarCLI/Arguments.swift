import Foundation
import HubbarHost
import HubbarProgram

/// The command was not written right, which is not the same as a program with a problem.
struct WrongUse: Error { let words: String }

/// What was typed after a command: plain words, and options that start with `--`.
struct Arguments {
    private var words: [String] = []
    private var options: [String: String] = [:]

    init(_ typed: [String], options allowed: Set<String>, switches: Set<String>) throws {
        var rest = typed[...]
        while let word = rest.popFirst() {
            guard word.hasPrefix("--") else {
                words.append(word)
                continue
            }
            let name = String(word.dropFirst(2))
            if switches.contains(name) { options[name] = "" } else if allowed.contains(name), let value = rest.popFirst() { options[name] = value } else {
                let known = allowed.union(switches).sorted().map { "--\($0)" }
                throw WrongUse(words: allowed.contains(name) ? "--\(name) needs a value" : "there is no --\(name) here\(known.isEmpty ? "" : ". There is: \(known.joined(separator: " "))")")
            }
        }
    }

    mutating func next(_ what: String) throws -> String {
        guard !words.isEmpty else { throw WrongUse(words: "missing \(what)") }
        return words.removeFirst()
    }

    mutating func rest() -> [String] {
        defer { words = [] }
        return words
    }

    func end() throws { if let extra = words.first { throw WrongUse(words: "\"\(extra)\" is one word too many") } }
    func has(_ name: String) -> Bool { options[name] != nil }
    subscript(name: String) -> String? { options[name] }
}

/// Finds programs and recordings, by name in the store or as files.
struct Shelf {
    let store: ProgramStore

    init() {
        let environment = ProcessInfo.processInfo.environment
        func folder(_ name: String) -> URL? { environment[name].map { URL(filePath: $0, directoryHint: .isDirectory) } }
        let standard = ProgramStore()
        // Another place to try things, away from what the app runs.
        store = ProgramStore(folder: folder("HUBBAR_PROGRAMS") ?? standard.folder, data: folder("HUBBAR_PROGRAM_DATA") ?? standard.data)
    }

    static func text(_ path: String) throws -> String {
        do { return try String(contentsOfFile: path, encoding: .utf8) } catch { throw ProgramError("can't read it: \(error.localizedDescription)", at: path) }
    }

    func program(_ name: String) throws -> ProgramText {
        guard name.hasSuffix(".hub") else { return try store.program(name) }
        let file = URL(filePath: name), beside = file.deletingLastPathComponent().appending(path: "lib")
        let libraries = FileManager.default.fileExists(atPath: beside.path) ? beside : store.folder.appending(path: "lib")
        return try ProgramStore.program(Self.text(name), named: file.deletingPathExtension().lastPathComponent, libraries: libraries)
    }

    /// The recording at `on`, or else what the app recorded of the program of this name. The one that
    /// runs gets what it did itself, so it comes out exactly as the app has it. Any other text is
    /// tried on all of the past. `onlyEnd` is enough for who only looks at the last moment.
    func recording(on: String?, for program: ProgramText, onlyEnd: Bool = false) throws -> Recording {
        if on == nil {
            let all = try store.recorder(program.name).history(moments: onlyEnd ? 1 : Recorder.enoughMoments), own = all.suffix(from: (all.lastIndex { $0.start?.program != program } ?? -1) + 1)
            if own.contains(where: { !$0.moments.isEmpty }) { return Recording(Array(own)) }
        }
        guard let past = try past(on: on, of: program.name, by: [program.compile()]) else { throw ProgramError("the app has recorded nothing for \"\(on ?? program.name)\". Give a recording with --on FILE; learn shows how to write one") }
        return past
    }

    /// What is recorded at `on` or of the program `name`, also from before its last change, as far back
    /// as `graphs` can be tried on while a person waits. Nil when there is nothing.
    func past(on: String?, of name: String, by graphs: [HubbarProgram.Graph]) throws -> Recording? {
        if let on, on.contains("/") || on.contains(".") { return try Recording(Self.text(on)) }
        // A program that looks at the time each second has a moment each second.
        let step = graphs.compactMap(\.step).min() ?? .infinity
        let past = try Recording(store.recorder(on ?? name).history(seconds: step * Double(Recorder.enoughMoments)))
        return past.moments.isEmpty ? nil : past
    }
}
