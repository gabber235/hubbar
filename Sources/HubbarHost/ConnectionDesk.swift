import Foundation
import HubbarCore
import Observation

/// Everything hubbar reads in one place, to look at and to change: the sources of `hubbar.json`, the
/// person's own connections, and the actions that need a key. The window changes it for the person,
/// `hubbarctl` for an agent. An agent can give a key, but never get one back or decide where a kept one
/// goes.
@MainActor @Observable
public final class ConnectionDesk {
    public typealias Editor = HubbarEngine.Editor
    public typealias Part = ConnectionShown.Part

    /// Only what goes to a person or agent: no key is ever in it.
    public struct Refusal: Error, LocalizedError, CustomStringConvertible {
        public let description: String
        public var errorDescription: String? { description }
        init(_ description: String) { self.description = description }
    }

    public private(set) var all: [ConnectionShown] = []
    /// Why some of it can't be shown.
    public private(set) var problem: String?
    /// The parts an agent asked the person to fill in.
    public private(set) var asked: Set<String> = []
    /// Tells the person that something waits for them.
    @ObservationIgnored public var tell: ((_ title: String, _ body: String) -> Void)?

    @ObservationIgnored private let engine: HubbarEngine
    @ObservationIgnored private let keys: SourceSecrets
    @ObservationIgnored private let connections: Connections
    @ObservationIgnored private let actions: Actions

    public init(engine: HubbarEngine, secrets: any SecretStore = LoginKeychain(), connections: Connections, actions: Actions) {
        self.engine = engine
        keys = SourceSecrets(store: secrets)
        self.connections = connections
        self.actions = actions
    }

    private static let source = "source:"

    // MARK: Looking

    /// Looks at the files, the Keychain and what was read last.
    public func look() async {
        engine.reload()
        var found = sources(), problems: [String] = []
        do { found += try await connections.shown() } catch { problems.append(ConnectionProblem(error).words) }
        do { found += try await actions.shown() } catch { problems.append(ConnectionProblem(error).words) }
        if found != all { all = found }
        let problem = problems.isEmpty ? nil : problems.joined(separator: ". ")
        if problem != self.problem { self.problem = problem }
        let waiting = Set(found.flatMap(\.parts).filter(\.isWaiting).map(\.id))
        if !asked.isSubset(of: waiting) { asked.formIntersection(waiting) }
    }

    /// The sources, those of one service together.
    private func sources() -> [ConnectionShown] {
        engine.config.sources.reduce(into: []) { found, source in
            guard let declaration = SourceKinds.adapter(for: source.kind)?.declaration else { return }
            let title = declaration.title(source), part = part(source, declaration)
            if let index = found.firstIndex(where: { $0.title == title }) { found[index].parts.append(part) } else {
                found.append(ConnectionShown(id: Self.source + title, title: title, names: Self.names[source.kind] ?? [], parts: [part]))
            }
        }
    }

    private static let names: [SourceConfig.Kind: [String]] = [
        .cliProxy: ["accounts", "budgets", "usage"], .antigravity: ["budgets", "usage"], .cloudCredits: ["credits"], .machine: ["machines", "machine-history"],
    ]

    private func part(_ source: SourceConfig, _ declaration: SourceDeclaration) -> Part {
        var part = Part(id: Self.source + source.id, title: source.displayName)
        part.canTurnOff = true
        part.isOn = source.enabled
        part.fields = Self.fields(of: declaration, in: source) { [keys] in (try? keys.has($0, of: source.id)) == true }
        part.missing = part.fields.filter { $0.isRequired && !$0.isSet }.map(\.label)
        guard source.enabled, part.missing.isEmpty else { return part }
        for moved in (try? keys.waiting(source)) ?? [] where !part.moves.contains(.init(moved)) { part.moves.append(.init(moved)) }
        guard part.moves.isEmpty else { return part }
        let readings = engine.readings
        part.problem = readings.health[source.id]?.errorMessage
        part.readAt = readings.lastSeen[source.id]
        part.says = says(source, readings)
        return part
    }

    private static func fields(of declaration: SourceDeclaration, in source: SourceConfig, has: (String) -> Bool) -> [ConnectionShown.Field] {
        var name = ConnectionShown.Field(id: "name", label: "Name", value: source.name ?? "")
        // Programs name machines, so there it matters.
        name.isDetail = declaration.kind != .machine
        return [name] + declaration.settings.map { setting in
            var field = ConnectionShown.Field(id: setting.key, label: setting.label, value: source.options[setting.key] ?? "", isRequired: setting.required)
            switch setting.input {
            case let .choice(choices):
                field.input = .choice
                field.choices = choices.map { .init(value: $0.value, label: $0.label) }
            case .seconds, .percent: field.isDetail = true
            case .url, .path: field.isDetail = declaration.kind == .cloudCredits
            }
            return field
        } + declaration.secrets.map { .init(id: $0.key, label: $0.words.prefix(1).uppercased() + $0.words.dropFirst(), input: .secret, isSet: has($0.key), isRequired: declaration.requires($0, in: source)) }
    }

    private func says(_ source: SourceConfig, _ readings: HubbarEngine.Readings) -> String? {
        switch source.kind {
        case .machine: return readings.machines.first { $0.id == source.id }?.name
        case .cloudCredits: return readings.credits.first { $0.sourceID == source.id }.map { "\($0.spent30dDollars.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))) in 30 days" }
        default:
            let count = readings.accounts.count { $0.sourceID == source.id }
            return count == 0 ? nil : "\(count) account\(count == 1 ? "" : "s")"
        }
    }

    // MARK: Changing

    /// The kinds of source someone can add, with the fields to fill in.
    public static var kinds: [ConnectionKind] {
        SourceKinds.all.map { adapter in
            let declaration = adapter.declaration, empty = SourceConfig(id: "", kind: declaration.kind)
            return ConnectionKind(id: declaration.kind.rawValue, title: declaration.kind == .cloudCredits ? "Prepaid credits" : declaration.title(empty), fields: fields(of: declaration, in: empty) { _ in false })
        }
    }

    /// Adds a source of a kind hubbar knows, and gives its part.
    @discardableResult
    public func add(_ kind: SourceConfig.Kind, _ values: [String: String], secrets: [String: String], by who: Editor) async throws -> String {
        let taken = Set(engine.config.sources.map(\.id))
        // What accounts and history are kept under, so the first hub has to have the id it always had.
        var id = kind == .cliProxy && !taken.contains(SourceConfig.firstHubID) ? SourceConfig.firstHubID : ""
        while id.isEmpty || taken.contains(id) { id = "\(kind.rawValue)-\(UUID().uuidString.prefix(5).lowercased())" }
        try save(SourceConfig(id: id, kind: kind), values, secrets, by: who)
        await look()
        return Self.source + id
    }

    /// Fills in fields. Fields that are not named stay as they are.
    public func save(_ part: String, _ values: [String: String], secrets: [String: String], by who: Editor) async throws {
        let secrets = secrets.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !secrets.values.contains("") else { throw Refusal("The key is empty.") }
        if part.hasPrefix(Self.source) { try save(source(part), values, secrets, by: who) } else {
            try await told {
                if part.hasPrefix("action:") {
                    guard values.isEmpty, let key = secrets["secret"], secrets.count == 1 else { throw ConnectionProblem("An action only takes its key, called secret") }
                    try await actions.save(part, key: key)
                } else { try await connections.save(part, values, secrets: secrets, by: who) }
            }
        }
        await connections.forget()
        await look()
    }

    private func save(_ old: SourceConfig, _ values: [String: String], _ secrets: [String: String], by who: Editor) throws {
        guard let declaration = SourceKinds.adapter(for: old.kind)?.declaration else { throw Refusal("hubbar can't change this kind of source.") }
        var source = old
        for (key, value) in values.mapValues({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) {
            if key == "name" { source.name = value.isEmpty ? nil : value } else {
                guard let setting = declaration.settings.first(where: { $0.key == key }) else {
                    if declaration.secrets.contains(where: { $0.key == key }) { throw Refusal("\(key) is a key. Give it with: hubbarctl secret") }
                    throw Refusal("There is no field \"\(key)\". There is: \((["name"] + declaration.settings.map(\.key)).joined(separator: " "))")
                }
                if let problem = Self.problem(with: value, for: setting) { throw Refusal(problem) }
                source.options[key] = value.isEmpty ? nil : value
            }
        }
        for key in secrets.keys where !declaration.secrets.contains(where: { $0.key == key }) { throw Refusal("There is no key \"\(key)\"\(declaration.secrets.isEmpty ? "" : ". There is: \(declaration.secrets.map(\.key).joined(separator: " "))")") }
        if let problem = engine.upsertSource(source, secrets: secrets, by: who) { throw Refusal(problem) }
    }

    private static func problem(with value: String, for setting: SourceDeclaration.Setting) -> String? {
        if value.isEmpty { return setting.required ? "\(setting.label) can't be empty." : nil }
        switch setting.input {
        case .url: return URL(string: value).flatMap(KeyAddress.init) == nil ? "\(setting.label) has to start with http:// or https://" : nil
        case .path: return nil
        case .seconds: return Double(value).map { $0 > 0 } == true ? nil : "\(setting.label) has to be a number of seconds."
        case .percent: return Double(value).map { (1 ... 100).contains($0) } == true ? nil : "\(setting.label) has to be from 1 to 100."
        case let .choice(choices): return choices.contains { $0.value == value } ? nil : "\(setting.label) is one of: \(choices.map(\.value).joined(separator: " "))"
        }
    }

    /// Lets the keys of a part go to the address the person was shown. For the person only.
    public func allow(_ part: String, at address: String) async throws {
        try await told {
            if part.hasPrefix(Self.source) { try engine.allowKeys(of: String(part.dropFirst(Self.source.count)), at: address) } else if part.hasPrefix("action:") { try await actions.allow(part, at: address) } else { try await connections.allow(part, at: address) }
        }
        await connections.forget()
        await look()
    }

    /// Takes a part away, and its keys out of the Keychain. For the person only.
    public func remove(_ part: String) async throws {
        if part.hasPrefix(Self.source) {
            let id = try source(part).id
            if case let .failure(refusal) = engine.replaceSources(engine.config.sources.filter { $0.id != id }) { throw Refusal(refusal.localizedDescription) }
        } else { try await told { try await connections.remove(part) } }
        await connections.forget()
        await look()
    }

    public func turn(_ part: String, on: Bool) async throws {
        var source = try source(part)
        source.enabled = on
        if let problem = engine.upsertSource(source, secrets: [:], by: .agent) { throw Refusal(problem) }
        await look()
    }

    /// The budgets, which decide which accounts count together.
    public var budgets: BudgetsShown { engine.budgetsShown }

    public func setBudgets(_ budgets: [Config.Budget]) throws {
        engine.reload()
        do { try engine.setBudgets(budgets) } catch { throw Refusal(error.localizedDescription) }
    }

    /// Reads it now, as a program would.
    public func read(_ part: String) async {
        if part.hasPrefix(Self.source) { engine.refresh() } else if let name = all.first(where: { $0.parts.contains { $0.id == part } })?.names.first { _ = await connections.read(name) }
        await look()
    }

    /// Asks the person to fill in or allow what a part waits for.
    public func ask(_ id: String) async throws {
        await look()
        guard let part = part(id) else { throw Refusal("There is no such connection.") }
        guard part.isWaiting else { return }
        guard asked.insert(id).inserted else { return }
        tell?(part.moves.isEmpty ? "\(part.title) needs \(part.missing.count == 1 ? part.missing[0].lowercased() : "a few things")" : "\(part.title) has a new address", "Open hubbar and go to Connections.")
    }

    public func part(_ id: String) -> Part? { all.lazy.flatMap(\.parts).first { $0.id == id } }

    private func source(_ part: String) throws -> SourceConfig {
        // As the file has it, so nothing written there meanwhile is lost.
        engine.reload()
        guard let source = engine.config.sources.first(where: { Self.source + $0.id == part }) else { throw Refusal("There is no such connection.") }
        return source
    }

    private func told<Value: Sendable>(_ body: () async throws -> Value) async throws -> Value {
        do { return try await body() } catch { throw Refusal(ConnectionProblem(error).words) }
    }
}
