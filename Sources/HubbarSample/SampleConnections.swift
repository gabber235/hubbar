import Foundation
import HubbarCore
import HubbarUI
import Observation

public extension Sample {
    /// The Connections page over made up services. What is typed there changes only what this holds.
    /// `waits` leaves a key open and moves an address, as an agent would.
    @MainActor static func connectionsModel(waits: Bool = false) -> ConnectionsModel {
        let desk = SampleDesk(waits: waits)
        return ConnectionsModel(ConnectionsActions(
            all: { desk.all }, kinds: SampleDesk.kinds, look: {},
            save: { desk.save($0, $1, $2) },
            add: { kind, values, _ in desk.add(kind, values) },
            allow: { id, address in desk.change(id) { $0.moves.removeAll { $0.to == address } } },
            remove: { id in desk.remove(id) },
            turn: { id, on in desk.change(id) { $0.isOn = on } },
            read: { _ in },
            budgets: { desk.budgets }, setBudgets: { desk.budgets.budgets = $0 }
        ))
    }
}

@MainActor @Observable
private final class SampleDesk {
    typealias Part = ConnectionShown.Part
    typealias Field = ConnectionShown.Field

    static let kinds = [
        ConnectionKind(id: "machine", title: "Machine agents", fields: machine("", "")),
        ConnectionKind(id: "cliProxy", title: "CLI Proxy", fields: [Field(id: "url", label: "Address", isRequired: true), Field(id: "key", label: "Management key", input: .secret, isRequired: true)]),
    ]

    private(set) var all: [ConnectionShown]
    var budgets = BudgetsShown(budgets: Sample.budgets, accounts: Sample.accounts.map { .init(id: $0.id.rawValue, name: $0.label) }, credits: [.init(id: "openrouter", name: "OpenRouter")])

    init(waits: Bool) {
        // Just read, so a picture says the same whenever it is drawn.
        let now = Date.now
        func part(_ id: String, _ title: String, _ says: String?, place: String? = nil, _ fields: [Field] = []) -> Part {
            var part = Part(id: id, title: title, place: place, fields: fields)
            (part.says, part.readAt) = (says, now)
            return part
        }
        var forge = part("source:forge", "Forge", "Forge", Self.machine("Forge", "http://forge.test:9410", hasToken: true))
        if waits { (forge.moves, forge.readAt) = ([.init(from: "http://forge.test:9410", to: "https://forge.example.net")], nil) }
        var tides = part("connection:tides", "Tides", nil, place: "https://tides.test")
        (tides.problem, tides.readAt) = ("Took too long to answer", nil)
        all = [
            ConnectionShown(id: "source:hub", title: "CLI Proxy", names: ["accounts", "budgets"], parts: [part("source:hub", "CLI Proxy", "4 accounts", [
                Field(id: "url", label: "Address", value: "http://hub.test:8317", isRequired: true),
                Field(id: "key", label: "Management key", input: .secret, isSet: true, isRequired: true),
                Field(id: "password", label: "Usage history password", input: .secret, isSet: false),
            ])]),
            ConnectionShown(id: "source:machines", title: "Machine agents", names: ["machines"], parts: [part("source:atlas", "Atlas", "Atlas", Self.machine("Atlas", "http://atlas.test:9410")), forge]),
            ConnectionShown(id: "connection:notes", title: "Notes", names: ["notes"], parts: [part("connection:notes", "Notes", "12 notes", place: "~/notes.json")]),
            ConnectionShown(id: "connection:tides", title: "Tides", names: ["tides"], parts: [tides]),
        ]
        guard waits else { return }
        var units = Field(id: "units", label: "Units", input: .choice, value: "metric"), key = Field(id: "key", label: "API key", input: .secret, isSet: false, isRequired: true)
        units.choices = [.init(value: "metric", label: "Celsius"), .init(value: "imperial", label: "Fahrenheit")]
        key.help = URL(string: "https://weather.test/keys")
        var weather = Part(id: "connection:weather", title: "Weather", place: "https://weather.test", fields: [Field(id: "city", label: "City", value: "Utrecht", isRequired: true), units, key])
        weather.missing = ["API key"]
        all.insert(ConnectionShown(id: "connection:weather", title: "Weather", names: ["weather"], parts: [weather]), at: 0)
    }

    private static func machine(_ name: String, _ url: String, hasToken: Bool = false) -> [Field] {
        [Field(id: "name", label: "Name", value: name), Field(id: "url", label: "Address", value: url, isRequired: true), Field(id: "token", label: "Token", input: .secret, isSet: hasToken)]
    }

    func change(_ id: String, _ body: (inout Part) -> Void) {
        for group in all.indices { for part in all[group].parts.indices where all[group].parts[part].id == id { body(&all[group].parts[part]) } }
    }

    func save(_ id: String, _ values: [String: String], _ secrets: [String: String]) {
        change(id) { part in
            for index in part.fields.indices {
                if let value = values[part.fields[index].id] { part.fields[index].value = value }
                if secrets[part.fields[index].id] != nil { part.fields[index].isSet = true }
            }
            part.missing = part.fields.filter { $0.isRequired && !$0.isSet }.map(\.label)
        }
    }

    func add(_ kind: String, _ values: [String: String]) {
        guard kind == "machine", let group = all.firstIndex(where: { $0.id == "source:machines" }) else { return }
        let name = values["name"] ?? "Machine"
        all[group].parts.append(Part(id: "source:\(name)", title: name, fields: Self.machine(name, values["url"] ?? "")))
    }

    func remove(_ id: String) {
        for group in all.indices { all[group].parts.removeAll { $0.id == id } }
        all.removeAll(where: \.parts.isEmpty)
    }
}
