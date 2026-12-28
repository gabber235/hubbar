import Foundation
import HubbarCore

/// What `hubbarctl` can ask of the running app. There is no way to ask for a key, and none to allow
/// an address or to take something away: those are the person's.
public struct DeskRequest: Codable, Sendable {
    public enum Command: String, Codable, Sendable { case list, add, set, secret, ask, budgets }

    public var command: Command
    /// The connection it is about, by id, name or title. For `add` the kind.
    public var about: String?
    public var values: [String: String] = [:]
    /// Keys to keep, by field.
    public var secrets: [String: String] = [:]
    /// For `budgets`: what they become. Without it nothing changes.
    public var budgets: [Config.Budget]?

    public init(_ command: Command, about: String? = nil, values: [String: String] = [:], secrets: [String: String] = [:]) {
        self.command = command
        self.about = about
        self.values = values
        self.secrets = secrets
    }
}

public struct DeskAnswer: Codable, Sendable {
    public var problem: String?
    public var connections: [ConnectionShown] = []
    /// The part the request was about.
    public var part: String?
    public var budgets: BudgetsShown?

    public init() {}
}

extension ConnectionDesk {
    /// Does what an agent asks.
    public func answer(_ request: DeskRequest) async -> DeskAnswer {
        var answer = DeskAnswer()
        do {
            await look()
            switch request.command {
            case .list: break
            case .budgets:
                if let budgets = request.budgets { try setBudgets(budgets) }
                answer.budgets = self.budgets
            case .add:
                guard let kind = Self.kinds.first(where: { $0.id == request.about }) else { throw Refusal("There is no kind \"\(request.about ?? "")\". There is: \(Self.kinds.map(\.id).joined(separator: " "))") }
                answer.part = try await add(.init(rawValue: kind.id), request.values, secrets: request.secrets, by: .agent)
            case .set, .secret:
                let part = try find(request.about)
                answer.part = part
                try await save(part, request.values, secrets: request.secrets, by: .agent)
            case .ask:
                let part = try find(request.about)
                answer.part = part
                try await ask(part)
            }
        } catch { answer.problem = String(describing: error) }
        answer.connections = all
        return answer
    }

    private func find(_ about: String?) throws -> String {
        let about = about ?? "", parts = all.flatMap { group in group.parts.map { (group, $0) } }
        if let exact = parts.first(where: { $0.1.id == about || $0.1.name == about }) { return exact.1.id }
        let named = parts.filter { group, part in part.title.lowercased() == about.lowercased() || group.parts.count == 1 && group.title.lowercased() == about.lowercased() }
        guard named.count < 2 else { throw Refusal("\"\(about)\" can be: \(named.map(\.1.name).joined(separator: " "))") }
        guard let one = named.first else { throw Refusal("There is no connection \"\(about)\". There is: \(parts.map(\.1.name).joined(separator: " "))") }
        return one.1.id
    }
}

extension ConnectionShown.Part {
    /// What to type for it: its id without what kind it is.
    public var name: String { id.hasPrefix("action:") ? id : id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? id }
}

public struct LineProblem: Error, CustomStringConvertible, Sendable {
    public let description: String
    init(_ description: String) { self.description = description }
}

/// The way from `hubbarctl` to the running app: a socket only this Mac's account can open. A key given
/// to `hubbarctl` goes through it, so it is in no file and no list of processes, and the app is the
/// only one that puts it into the Keychain.
public final class DeskLine: Sendable {
    public static var usual: URL { ProgramStore.home.appending(path: "Library/Application Support/hubbar/hubbar.sock") }

    private static let longest = 1 << 20

    private let source: any DispatchSourceRead
    private let file: URL
    /// Tells its own socket from one another copy of the app put there since.
    private let made: ino_t

    /// Listens until it goes away.
    public init(at file: URL = DeskLine.usual, answer: @escaping @Sendable (DeskRequest) async -> DeskAnswer) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = try Self.open()
        // What an app that stopped left behind. Whoever still listens there would no longer be found.
        unlink(file.path)
        let bound = try Self.withAddress(file) { bind(line, $0, $1) }
        guard bound == 0, chmod(file.path, 0o600) == 0, listen(line, 8) == 0 else {
            close(line)
            throw LineProblem("can't listen at \(file.path)")
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: line, queue: .global(qos: .userInitiated))
        source.setEventHandler {
            let caller = accept(line, nil, nil)
            guard caller >= 0 else { return }
            DispatchQueue.global(qos: .userInitiated).async { Self.serve(caller, answer) }
        }
        source.setCancelHandler { close(line) }
        source.resume()
        self.source = source
        self.file = file
        made = Self.number(of: file)
    }

    deinit { stop() }

    public func stop() {
        guard !source.isCancelled else { return }
        source.cancel()
        if Self.number(of: file) == made { unlink(file.path) }
    }

    private static func number(of file: URL) -> ino_t {
        var about = stat()
        return lstat(file.path, &about) == 0 ? about.st_ino : 0
    }

    private static func serve(_ caller: Int32, _ answer: @escaping @Sendable (DeskRequest) async -> DeskAnswer) {
        var user = uid_t.max, group = gid_t.max
        guard getpeereid(caller, &user, &group) == 0, user == getuid(), calm(caller, seconds: 5), let data = try? read(caller), let request = try? JSONDecoder().decode(DeskRequest.self, from: data) else {
            close(caller)
            return
        }
        Task {
            let data = (try? JSONEncoder().encode(await answer(request))) ?? Data()
            DispatchQueue.global(qos: .userInitiated).async {
                write(caller, data)
                close(caller)
            }
        }
    }

    /// Asks the running app.
    public static func ask(_ request: DeskRequest, at file: URL = DeskLine.usual) throws -> DeskAnswer {
        let line = try open()
        defer { close(line) }
        guard try withAddress(file, { connect(line, $0, $1) }) == 0 else { throw LineProblem("hubbar doesn't answer. Open it, or update it if it is older than hubbarctl") }
        guard calm(line, seconds: 60) else { throw LineProblem("hubbar can't be asked") }
        write(line, try JSONEncoder().encode(request))
        shutdown(line, SHUT_WR)
        guard let answer = try? JSONDecoder().decode(DeskAnswer.self, from: read(line)) else { throw LineProblem("hubbar gave no answer that can be read. It may be another version than hubbarctl") }
        return answer
    }

    // MARK: The socket

    private static func open() throws -> Int32 {
        let line = socket(AF_UNIX, SOCK_STREAM, 0)
        guard line >= 0 else { throw LineProblem("no socket can be made") }
        return line
    }

    /// Nobody holds the line longer than this, and one that hangs up is no signal that ends the app.
    private static func calm(_ line: Int32, seconds: Int) -> Bool {
        var time = timeval(tv_sec: seconds, tv_usec: 0), on: Int32 = 1
        let size = socklen_t(MemoryLayout<timeval>.size)
        return setsockopt(line, SOL_SOCKET, SO_RCVTIMEO, &time, size) == 0 && setsockopt(line, SOL_SOCKET, SO_SNDTIMEO, &time, size) == 0
            && setsockopt(line, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    private static func withAddress<Result>(_ file: URL, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result) throws -> Result {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(file.path.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw LineProblem("the path of the socket is too long: \(file.path)") }
        withUnsafeMutableBytes(of: &address.sun_path) { room in path.withUnsafeBytes { room.copyMemory(from: $0) } }
        return withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    /// Everything until the other side is done.
    private static func read(_ line: Int32) throws -> Data {
        var data = Data(), room = [UInt8](repeating: 0, count: 1 << 14)
        while true {
            let count = Darwin.read(line, &room, room.count)
            guard count >= 0, data.count + count <= longest else { throw LineProblem("too much, or nothing in time") }
            if count == 0 { return data }
            data.append(contentsOf: room[..<count])
        }
    }

    private static func write(_ line: Int32, _ data: Data) {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(line, bytes.baseAddress! + sent, bytes.count - sent)
                guard count > 0 else { return }
                sent += count
            }
        }
    }
}
