import Foundation
import Synchronization

/// A program as written, with every library it uses, so it can be built again later without the
/// files it came from.
public struct ProgramText: Codable, Hashable, Sendable {
    public let name: String
    public let text: String
    /// The libraries of the person's own, by name. The standard one comes with hubbar.
    public let libraries: [String: String]

    public init(name: String, text: String, libraries: [String: String] = [:]) {
        self.name = name
        self.text = text
        self.libraries = libraries
    }

    /// The libraries a text asks for that don't come with hubbar, for whoever has to find them.
    public static func wanted(by text: String, named name: String) throws -> [String] {
        var parser = try Parser(text, file: name)
        return try parser.program().compactMap { if case let .use(library) = $0.body, Library.standard[library] == nil { library } else { nil } }
    }

    /// The text of a file its code points into: the program's own or a library's.
    public func source(of file: String) -> String? {
        if file == name + ".hub" { return text }
        let library = String(file.dropLast(".hub".count))
        return Library.standard[library] ?? libraries[library]
    }

    /// Builds the program. It has names, functions and lists, and no recursion, no endless loops and
    /// no way to reach anything outside, so every program ends.
    ///
    /// Nested code takes stack, and how much a caller has left is not known. So this builds on a
    /// thread of its own, with room for the deepest program the limits allow, and waits for it.
    public func compile() throws -> Graph {
        let result = Mutex<Result<Graph, any Error>?>(nil)
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            let built = Result { try build() }
            result.withLock { $0 = built }
            done.signal()
        }
        thread.stackSize = 16 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
        done.wait()
        guard let built = result.withLock({ $0 }) else { throw ProgramError("could not be built") }
        return try built.get()
    }

    private func build() throws -> Graph {
        let file = name + ".hub"
        var expander = Expander()
        var used: Set<String> = []
        var parser = try Parser(text, file: file)
        for statement in try parser.program() {
            if case let .use(name) = statement.body { try use(name, at: statement.place, &used, &expander) } else { try expander.run(statement) }
        }
        do { return try expander.finish() } catch let error as ProgramError { throw error.at(file) }
    }

    /// Takes in a library's functions, after those of the libraries it uses itself. Each comes in once,
    /// so two that use each other are no problem.
    private func use(_ name: String, at place: Place, _ used: inout Set<String>, _ expander: inout Expander) throws {
        guard used.insert(name).inserted else { return }
        guard let shared = Library.standard[name] ?? libraries[name] else { throw ProgramError("there is no library \"\(name)\"", at: place) }
        var library = try Parser(shared, file: name + ".hub")
        for statement in try library.program() {
            switch statement.body {
            case let .use(other): try use(other, at: statement.place, &used, &expander)
            case .function: try expander.run(statement)
            default: throw ProgramError("a library holds only functions", at: statement.place)
            }
        }
    }
}
