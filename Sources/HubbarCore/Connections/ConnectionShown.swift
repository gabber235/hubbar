import Foundation

/// Something hubbar reads, as the window and `hubbarctl` show it. It never holds a key, only whether
/// there is one.
public struct ConnectionShown: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// What it is called after what answers there, such as CLI Proxy.
    public var title: String
    /// The names a program reads it by, in `source("…")`.
    public var names: [String]
    public var parts: [Part]

    public init(id: String, title: String, names: [String], parts: [Part]) {
        self.id = id
        self.title = title
        self.names = names
        self.parts = parts
    }

    /// One of several that belong together, such as one machine. Most have just one.
    public struct Part: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var title: String
        /// The address or file it is read from, when that is no field.
        public var place: String?
        public var fields: [Field]
        /// The labels of what has to be filled in before it can be read.
        public var missing: [String] = []
        /// The addresses keys wait to be allowed for. Each is a question of its own.
        public var moves: [Move] = []
        public var problem: String?
        /// What it answered, in a few words.
        public var says: String?
        public var readAt: Date?
        public var isOn = true
        public var canTurnOff = false
        public var canRemove = true

        public init(id: String, title: String, place: String? = nil, fields: [Field] = []) {
            self.id = id
            self.title = title
            self.place = place
            self.fields = fields
        }

        /// Whether it waits for something to be filled in or allowed.
        public var isWaiting: Bool { isOn && (!missing.isEmpty || !moves.isEmpty) }
    }

    public struct Move: Codable, Hashable, Sendable {
        /// Nil when the key was never sent anywhere.
        public var from: String?
        public var to: String

        public init(from: String?, to: String) {
            self.from = from
            self.to = to
        }

        public init(_ moved: KeyMoved) { self.init(from: moved.from?.description, to: moved.to.description) }
    }

    /// One thing to fill in.
    public struct Field: Codable, Equatable, Identifiable, Sendable {
        public enum Input: String, Codable, Sendable { case text, choice, secret }

        public struct Choice: Codable, Equatable, Sendable {
            public var value: String
            public var label: String

            public init(value: String, label: String) {
                self.value = value
                self.label = label
            }
        }

        public var id: String
        public var label: String
        public var input: Input
        /// Always empty for a secret.
        public var value: String
        /// Whether it is filled in, also for a secret.
        public var isSet: Bool
        public var isRequired: Bool
        public var choices: [Choice] = []
        /// Where to get it.
        public var help: URL?
        /// Fine as it is for nearly everyone.
        public var isDetail = false

        public init(id: String, label: String, input: Input = .text, value: String = "", isSet: Bool? = nil, isRequired: Bool = false) {
            self.id = id
            self.label = label
            self.input = input
            self.value = input == .secret ? "" : value
            self.isSet = isSet ?? !value.isEmpty
            self.isRequired = isRequired
        }
    }

    public var isWaiting: Bool { parts.contains(where: \.isWaiting) }
}

/// A service hubbar knows by itself, to add one of.
public struct ConnectionKind: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var fields: [ConnectionShown.Field]

    public init(id: String, title: String, fields: [ConnectionShown.Field]) {
        self.id = id
        self.title = title
        self.fields = fields
    }
}
