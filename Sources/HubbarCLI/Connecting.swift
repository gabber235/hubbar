import Foundation
import HubbarCore
import HubbarHost

let connecting = """
A connection of your own is an entry in ~/.config/hubbar/connections.json. A program reads it with source("weather").

{
  "weather": {
    "title": "Weather",
    "url": "https://api.example.com/now?city={city}&units={units}",
    "headers": { "Authorization": "Bearer {key}" },
    "fields": [
      { "name": "city", "label": "City", "value": "Utrecht" },
      { "name": "units", "choices": [{ "value": "metric", "label": "Celsius" }, { "value": "imperial", "label": "Fahrenheit" }], "value": "metric" },
      { "name": "key", "label": "API key", "secret": true, "help": "https://example.com/keys" }
    ]
  }
}

A field has a name and may have a label, a value, choices, "optional": true, and help: the page where to get it.
A field that is the whole address goes first: "url": "{address}/now". Elsewhere a value is one part of the address.
"secret": true is for a key. It is never in the file:
  you have it          print-the-key | hubbarctl secret weather key
  only the person has  hubbarctl ask weather
A key belongs to the address it was given for. When that changes, the person is asked before the key goes there,
unless you give a key along. {"file": "~/notes.json"} reads a file, and {"each": {"one": {...}}} reads several as one.
See what is there and what it needs with: hubbarctl connections
"""

/// Every connection with its fields. The running app knows most; without it, only what there is.
func connections(json: Bool) async throws {
    let answer: DeskAnswer
    do { answer = try DeskLine.ask(DeskRequest(.list)) } catch let problem as LineProblem {
        let all = try await Connections().list()
        note("\(problem). This is only what a program can ask for")
        if json { try sayJSON(all.map(\.name)) } else { say(all.map { "\($0.name): \($0.about)" }.joined(separator: "\n")) }
        return
    }
    if json { return try sayJSON(answer.connections) }
    say(answer.connections.map(told).joined(separator: "\n\n"))
    say("\nhubbar's own: " + (try await Connections().list()).map(\.name).filter { name in !answer.connections.contains { $0.names.first == name && $0.id.hasPrefix("connection:") } }.joined(separator: " "))
}

private func told(_ one: ConnectionShown) -> String {
    ([one.title + (one.names.isEmpty ? "" : ", read with \(one.names.map { "source(\"\($0)\")" }.joined(separator: " "))")] + one.parts.map(told)).joined(separator: "\n")
}

private func told(_ part: ConnectionShown.Part) -> String {
    let state = if !part.isOn { "turned off" } else if !part.missing.isEmpty { "NEEDS \(part.missing.joined(separator: ", "))" } else if !part.moves.isEmpty { "WAITS until the person allows \(part.moves.map(\.to).joined(separator: " and "))" }
        else if let problem = part.problem { "FAILS \(problem)" } else if let at = part.readAt { "read \(ageWords(since: at, now: Date()))" } else { "not read yet" }
    return (["  \(part.name)\(part.title == part.name ? "" : " (\(part.title))"): \(state)\(part.place.map { ", \($0)" } ?? "")"] + part.fields.map { field in
        "    \(field.id)\(field.input == .secret ? ": \(field.isSet ? "a key is kept" : "no key")" : " = \(field.value)")\(field.choices.isEmpty ? "" : ", one of \(field.choices.map(\.value).joined(separator: " "))")"
    }).joined(separator: "\n")
}

/// Asks the app, and says what came of it.
@discardableResult
private func ask(_ request: DeskRequest) throws -> ConnectionShown.Part? {
    let answer = try DeskLine.ask(request)
    if let problem = answer.problem { throw LineSaid(description: problem) }
    return answer.part.flatMap { id in answer.connections.lazy.flatMap(\.parts).first { $0.id == id } }
}

private struct LineSaid: Error, CustomStringConvertible { let description: String }

func connect(_ name: String, isNew: Bool, _ typed: [String]) throws {
    let values = try typed.reduce(into: [String: String]()) { values, word in
        let parts = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { throw WrongUse(words: "\"\(word)\" is not FIELD=VALUE") }
        values[String(parts[0])] = String(parts[1])
    }
    guard isNew || !values.isEmpty else { throw WrongUse(words: "missing FIELD=VALUE") }
    if let part = try ask(DeskRequest(isNew ? .add : .set, about: name, values: values)) { say(told(part)) }
}

func secret(_ name: String, _ field: String?) throws {
    guard isatty(STDIN_FILENO) == 0 else { throw WrongUse(words: "the key comes in through a pipe, such as: print-the-key | hubbarctl secret \(name)") }
    guard let key = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { throw LineSaid(description: "no key came in") }
    let answer = try DeskLine.ask(DeskRequest(.list))
    var fields = Set<String>()
    for part in answer.connections.flatMap(\.parts) where [part.name, part.id].contains(name) || part.title.lowercased() == name.lowercased() { fields.formUnion(part.fields.filter { $0.input == .secret }.map(\.id)) }
    guard let field = field ?? (fields.count == 1 ? fields.first : nil) else { throw LineSaid(description: fields.isEmpty ? "\"\(name)\" takes no key. See: hubbarctl connections" : "which key? \(fields.sorted().joined(separator: " "))") }
    if let part = try ask(DeskRequest(.secret, about: name, secrets: [field: key])) { say(told(part)) }
}

func ask(_ name: String, wait: Double) async throws -> Int32 {
    guard let part = try ask(DeskRequest(.ask, about: name)) else { return 1 }
    guard part.isWaiting else {
        say(told(part))
        return 0
    }
    note("asked. It is under Connections in hubbar's window")
    let end = Date(timeIntervalSinceNow: wait)
    while Date() < end {
        try await Task.sleep(for: .seconds(2))
        let now = try DeskLine.ask(DeskRequest(.list)).connections.lazy.flatMap(\.parts).first { $0.id == part.id }
        guard let now else { throw LineSaid(description: "the person took it away") }
        if !now.isWaiting {
            say(told(now))
            return 0
        }
    }
    note("not answered yet. Ask again later, or look with: hubbarctl connections")
    return 1
}

/// Tells the budgets, or changes them to what a file says. Either the list or all that was told is fine.
func budgets(_ file: String?) throws {
    struct Told: Decodable { let budgets: [Config.Budget] }
    var request = DeskRequest(.budgets)
    if let file {
        let data = try Data(contentsOf: URL(filePath: file))
        do { request.budgets = try (try? JSONDecoder().decode(Told.self, from: data).budgets) ?? JSONDecoder().decode([Config.Budget].self, from: data) } catch {
            throw LineSaid(description: "\(file) holds no budgets. See how they are written with: hubbarctl budgets")
        }
    }
    let answer = try DeskLine.ask(request)
    if let problem = answer.problem { throw LineSaid(description: problem) }
    if let budgets = answer.budgets { try sayJSON(budgets) }
}
