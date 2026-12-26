import Foundation
import HubbarProgram

/// What asking a connection, or having something done, gave.
public enum Reply: Sendable, Equatable {
    case reply(JSON)
    case failure(String)
}

/// Whether something a program asks for may be done.
public enum Permit: Sendable, Equatable {
    case allowed
    /// Only once the person says yes to this.
    case ask(String)
    case refused(String)
}

/// Everything a running program can reach. A replay has none of it, so it can't do anything.
public struct Outside: Sendable {
    /// Reads a connection. A reply that is at most so many seconds old will do.
    var read: @Sendable (_ source: String, _ age: Double) async -> Reply
    var permit: @Sendable (_ program: String, Request) async -> Permit
    var carryOut: @Sendable (_ program: String, Request) async -> Reply
    var tell: @MainActor @Sendable (_ program: String, Frame.Notice) -> Void

    init(
        read: @escaping @Sendable (_ source: String, _ age: Double) async -> Reply,
        permit: @escaping @Sendable (_ program: String, Request) async -> Permit = { _, _ in .refused("nothing can be done here") },
        carryOut: @escaping @Sendable (_ program: String, Request) async -> Reply = { _, _ in .failure("nothing can be done here") },
        tell: @escaping @MainActor @Sendable (_ program: String, Frame.Notice) -> Void = { _, _ in }
    ) {
        self.read = read
        self.permit = permit
        self.carryOut = carryOut
        self.tell = tell
    }

    /// The person's connections and what they allowed.
    public init(connections: Connections, actions: Actions, tell: @escaping @MainActor @Sendable (_ program: String, Frame.Notice) -> Void) {
        self.init(
            read: { await connections.read($0, atMost: $1) },
            permit: { await actions.permit($0, $1) },
            carryOut: { await actions.carryOut($0, $1) },
            tell: tell
        )
    }
}
