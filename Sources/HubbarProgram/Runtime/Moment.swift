import Foundation

/// One line of a recording: a time, and what arrived then: replies and failures, or one press. A
/// line with only a time is a tick. Lines of the same time happen in the order they are written.
public struct Moment: Hashable, Sendable {
    public struct Press: Codable, Hashable, Sendable {
        public let button: String
        public let about: String?

        public init(_ button: String, about: String? = nil) {
            self.button = button
            self.about = about
        }
    }

    /// What came of a request that a press made: a reply, a problem, or neither when the person was
    /// asked and said no.
    public struct Result: Codable, Hashable, Sendable {
        public let id: Int
        public let reply: JSON?
        public let problem: String?

        public init(id: Int, reply: JSON? = nil, problem: String? = nil) {
            self.id = id
            self.reply = reply
            self.problem = problem
        }
    }

    public var at: Double
    public var replies: [String: JSON]
    /// The sources that replied exactly what they did the time before, which is not written out again.
    public var same: Set<String> = []
    public var failures: [String: String]
    public var press: Press?
    public var results: [Result]
    /// The time zone from now on, such as "Europe/Amsterdam". Clock times are read in it.
    public var zone: String?
    /// The items whose menu is open from now on, for a program that looks at that.
    public var open: Set<String>?

    public init(at: Double, replies: [String: JSON] = [:], failures: [String: String] = [:], press: Press? = nil, results: [Result] = [], zone: String? = nil, open: Set<String>? = nil) {
        self.at = at
        self.replies = replies
        self.failures = failures
        self.press = press
        self.results = results
        self.zone = zone
        self.open = open
    }
}

extension Moment {
    /// This moment as short as it can be written after `state`, and with everything in it again.
    public func shortened(after state: RuntimeState) -> Moment {
        var moment = self
        moment.same.formUnion(replies.keys.filter { state.latest[$0]?.reply == replies[$0] })
        for name in moment.same { moment.replies[name] = nil }
        return moment
    }

    func whole(after state: RuntimeState) -> Moment {
        guard !same.isEmpty else { return self }
        var moment = self
        for name in same { moment.replies[name] = state.latest[name]?.reply }
        moment.same = []
        return moment
    }
}

extension Moment: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable { case at, replies, same, failures, press, results, zone, open }

    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        let known = Set(CodingKeys.allCases.map(\.rawValue))
        if let unknown = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue).filter({ !known.contains($0) }).min() {
            throw ProgramError("a moment has no \"\(unknown)\". Known: \(known.sorted().joined(separator: " "))")
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        at = try container.decode(Double.self, forKey: .at)
        replies = try container.decodeIfPresent([String: JSON].self, forKey: .replies) ?? [:]
        same = try container.decodeIfPresent(Set<String>.self, forKey: .same) ?? []
        failures = try container.decodeIfPresent([String: String].self, forKey: .failures) ?? [:]
        press = try container.decodeIfPresent(Press.self, forKey: .press)
        results = try container.decodeIfPresent([Result].self, forKey: .results) ?? []
        zone = try container.decodeIfPresent(String.self, forKey: .zone)
        open = try container.decodeIfPresent(Set<String>.self, forKey: .open)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(at, forKey: .at)
        if !replies.isEmpty { try container.encode(replies, forKey: .replies) }
        if !same.isEmpty { try container.encode(same.sorted(), forKey: .same) }
        if !failures.isEmpty { try container.encode(failures, forKey: .failures) }
        try container.encodeIfPresent(press, forKey: .press)
        if !results.isEmpty { try container.encode(results, forKey: .results) }
        try container.encodeIfPresent(zone, forKey: .zone)
        try container.encodeIfPresent(open?.sorted(), forKey: .open)
    }
}

/// What happened to a program: optionally what it was and remembered at the start, then every
/// moment since. With that start it is complete: replaying it gives what the app did.
public struct Recording: Sendable {
    /// Written where a program begins or takes over from the one before.
    public struct Start: Codable, Sendable {
        /// Raised when the same program and moments would give something else than before.
        public static let semantics = 1

        public var semantics = Self.semantics
        public let program: ProgramText
        public let state: RuntimeState

        public init(program: ProgramText, state: RuntimeState) {
            self.program = program
            self.state = state
        }
    }

    public var start: Start?
    public var moments: [Moment]
    /// Every program that ran in it, when it came from the app: a change since doesn't end it.
    public var programs: [ProgramText]

    public init(start: Start? = nil, moments: [Moment]) {
        self.start = start
        self.moments = moments
        programs = start.map { [$0.program] } ?? []
    }

    /// Reads one JSON value per line, through every program that took over in it.
    public init(_ text: String) throws { self.init(try Self.sections(text)) }

    /// Several that follow on each other, as one: all that happened since the first began.
    public init(_ sections: [Recording]) {
        self.init(start: sections.first?.start, moments: sections.flatMap(\.moments))
        programs = sections.flatMap(\.programs)
    }

    /// A recording for each program that ran in it, each complete by itself. A last line without its
    /// line break is one still being written, and is left out when the recording comes from the app.
    public static func sections(_ text: String) throws -> [Recording] {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { ($0.offset + 1, $0.element) }
        let isApps = lines.first?.1.hasPrefix(startMark) == true
        if isApps, !text.hasSuffix("\n") { lines = lines.dropLast() }
        var sections: [Recording] = []
        for (number, line) in lines where !line.allSatisfy(\.isWhitespace) {
            if isApps, line.hasPrefix(startMark) {
                let start = try decode(Start.self, line, line: number, like: "the start of a recording")
                guard start.semantics == Start.semantics else { throw ProgramError("made by another version of hubbar, which may have worked things out differently", at: "recording") }
                sections.append(Recording(start: start, moments: []))
            } else {
                if sections.isEmpty { sections.append(Recording(moments: [])) }
                sections[sections.count - 1].moments.append(try decode(Moment.self, line, line: number, like: "a moment like {\"at\": 0, \"replies\": {}}"))
            }
        }
        return sections.isEmpty ? [Recording(moments: [])] : sections
    }

    private static let startMark = "{\"program\""

    /// One line of the file, with its line break.
    public static func line(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value) + Data("\n".utf8)
    }

    private static func decode<Line: Decodable>(_ type: Line.Type, _ text: Substring, line: Int, like form: String) throws -> Line {
        let place = "recording line \(line)"
        do {
            return try JSONDecoder().decode(type, from: Data(text.utf8))
        } catch let error as ProgramError {
            throw error.at(place)
        } catch {
            throw ProgramError("not \(form): \(error)", at: place)
        }
    }
}
