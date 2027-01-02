import CryptoKit
import Foundation

public typealias NodeID = Int

/// Every kind of work a program can hold. The set is closed: a program picks from it and can't add
/// to it, so whatever it builds can be drawn, explained and replayed. Nothing here knows about
/// machines, subscriptions or any other subject.
enum Operation: Hashable, Sendable {
    case constant(Value)
    /// The latest reply of something outside. The host asks for it; the program only says what it
    /// wants and how often.
    case source(String, every: Double)
    /// Whether that source replied in this very moment.
    case arrived(String)
    /// When that source last replied.
    case replied(String)
    /// The managed time, in whole steps of `every` seconds. Between two steps it stands still, so
    /// looking or pressing in between can't change what follows from it.
    case now(every: Double)
    /// Whether a button was pressed in this moment. An input narrows it to one about that.
    case pressed(String)
    /// What the pressed button was about.
    case about(String)
    /// Whether the menu under that item is open.
    case menuOpen(String)
    /// Whether what a button asked for is still being done, and what came of it. An input narrows it
    /// to the button about that.
    case waiting(String), answer(String)
    /// What a slot kept at the end of the moment before, or its input when it kept nothing yet.
    case previous(String)
    /// The readings of its input that came in over the last `over` seconds, one per `every`.
    /// `sources` are those the input is read from: one of them must reply for a reading to count.
    case history(String, over: Double, every: Double, sources: [String])
    /// Named parts of a reply, for a `for`. A list takes its names from the field `by`.
    case entries(path: String, by: String?)
    /// The name and the value of the entry a `for` is working on.
    case key, item
    /// A list from further out, for the entry around where it is gone over.
    case again
    /// A list gone through in order, each entry with what the one before carried on. Inputs: the
    /// list, then what is carried in at the start. The number tells one `for` from another.
    case walk(Int)
    /// What was carried to this entry, by its place among what the `for` carries.
    case carried(Int)
    /// So many rows, each with its number from 0 as `index`.
    case steps(Int)
    /// Inputs: the collection, then a value per field. Gathers what each entry gave.
    case collect(fields: [String])
    /// Rows written out by hand. Inputs: every field of the first row, then of the next.
    case table(keys: [String], fields: [String])
    case has
    case read(path: String, as: Value.Kind)
    case arithmetic(Arithmetic)
    case round(digits: Int)
    case floor
    /// The hour, day of the week or midnight before a time, in the person's time zone.
    case clock(ClockPart)
    /// A number from 0 up to 1 that follows from its inputs alone.
    case draw
    case compare(Comparison)
    case and, or, not
    case isKnown, isMissing, isFailed
    /// Why its input is missing or failed, as text.
    case reason
    /// Inputs: numbers, or a history, or rows of which it takes a field.
    case reduce(Reduction, field: String?)
    /// The value so much of a field's numbers is at or below.
    case quantile(Double, field: String)
    case count
    /// The name of the row with the highest score. One that is not known can't win.
    case highest(String)
    /// Inputs: a name, then rows.
    case pick(String)
    /// The part of a reply with a name. Inputs: the name, then the entries.
    case entry
    /// Inputs: rows, then a place counted from 0.
    case at(String)
    /// Rows by a field, highest or lowest first. Those not known come last, in their old order.
    case rank(String, highestFirst: Bool)
    case only(String)
    case limit(Int)
    /// Inputs: a condition and a result per case, then the result otherwise.
    case choose(cases: [String], otherwise: String)
    case format(Template)
    /// Inputs of these: what is shown or said, then the tone as text.
    case label(View.Style)
    case icon
    case drawing(Drawing)
    /// Inputs end with the mark and then what it is expected to come to, when it has those.
    case meter(View.Shape, mark: Bool, then: Bool)
    case chart, chartRows(String)
    /// Inputs end with the level to compare with, when it has one.
    /// With the field that names each, when it isn't the row's own name.
    case bars(String, names: String?, level: Bool, done: Bool)
    case parts(String, names: String?)
    /// Inputs: the rows, the tone, the times at both ends, and what the highest is when told.
    case timeline(String?, of: Bool)
    /// Inputs: the title, then what it is about and what it asks for, when it has those.
    case button(press: String, about: Bool, asks: Bool)
    case request(String, arguments: [String])
    case stack(View.Axis, gap: Double?, align: View.Align?)
    /// Input: the tone as text.
    case shape(View.Form)
    case padded(Double)
    case grid(across: Int)
    case over
    case fits(within: Double?)
    case sized(width: Double?, height: Double?)
    /// Inputs: what is there, then what opens beside it.
    case hover
    /// Inputs: the title, the body, and whether it is due.
    case message
    /// Inputs: whether it is active, then the parts.
    case card
    case rowViews(String, View.Axis, gap: Double?, align: View.Align?)
    case fixed(View)

    enum Arithmetic: String, Sendable { case plus = "+", minus = "-", times = "*", over = "/" }
    enum Comparison: String, Sendable { case equal = "==", unequal = "!=", less = "<", atMost = "<=", more = ">", atLeast = ">=" }
    enum Reduction: String, Sendable, CaseIterable { case least, most, sum, average, middle, first, last, trend }
    enum ClockPart: String, Sendable { case hour, weekday, midnight }
}

struct Node: Hashable, Sendable {
    let operation: Operation
    let inputs: [NodeID]
    let kind: Value.Kind
    /// The collection this node is worked out for, once per entry; that one can itself be worked out
    /// for each entry of another. Nil when it is worked out once.
    let each: NodeID?
}

/// A program, complete before anything runs. Inputs always come before the nodes using them, so
/// it has no cycles; only slots and histories carry something to the next moment.
public struct Graph: Sendable {
    struct Slot: Sendable {
        let next: NodeID
        let each: NodeID?
    }

    /// A `for` that carries: every node inside it in order, and what each entry carries on.
    struct Walk: Sendable {
        let members: [NodeID]
        let nexts: [NodeID]
    }

    let nodes: [Node]
    /// What the author called a node, for people. Names don't change what a program does.
    let names: [NodeID: String]
    /// Every word of the code that stands for something, in the order it was built.
    public let code: [CodeMark]
    let outputs: [String: NodeID]
    let slots: [String: Slot]
    let walks: [NodeID: Walk]
    let histories: [String: NodeID]
    /// The presses that ask for something, each with the lists whose entries have such a button.
    let asking: [String: Set<NodeID>]
    /// The lists something is worked out for each entry of.
    let lists: Set<NodeID>
    /// The steps the program looks at the time in.
    let ticks: Set<Double>
    /// The shortest of those, in seconds. Nil when it doesn't look at the time.
    public var step: Double? { ticks.min() }
    /// The items of which it matters whether their menu is open.
    public let watched: Set<String>
    /// How often each source is asked, in seconds. One asked for twice is asked at the faster pace.
    public let sources: [String: Double]

    /// The menu bar items it shows, by name. Each can have a menu of the same name.
    public var items: [String] { surfaces.filter { $0.hasPrefix(Surface.bar) }.map { String($0.dropFirst(Surface.bar.count)) } }
    public var surfaces: [String] { outputs.keys.sorted() }

    /// The actions it could ever ask for, known without running it.
    public var actions: [String] {
        Set(nodes.compactMap { if case let .request(action, _) = $0.operation { action } else { nil } }).sorted()
    }

    /// The same for two programs that do the same work in the same way, whatever their names, layout
    /// or order.
    public let fingerprint: String

    init(nodes: [Node], names: [NodeID: String], code: [CodeMark], outputs: [String: NodeID], slots: [String: Slot], carrying: [NodeID: [NodeID]]) {
        self.nodes = nodes
        self.names = names
        self.code = code
        self.outputs = outputs
        self.slots = slots
        walks = carrying.reduce(into: [:]) { walks, one in walks[one.key] = Walk(members: nodes.indices.filter { nodes[$0].each == one.key }, nexts: one.value) }
        histories = nodes.enumerated().reduce(into: [:]) { if case let .history(name, _, _, _) = $1.element.operation { $0[name] = $1.offset } }
        asking = nodes.reduce(into: [:]) { if case let .button(press, _, true) = $1.operation { $0[press, default: []].formUnion($1.each.map { [$0] } ?? []) } }
        lists = Set(nodes.compactMap(\.each)).union(slots.values.compactMap(\.each))
        watched = Set(nodes.compactMap { if case let .menuOpen(item) = $0.operation { item } else { nil } })
        ticks = Set(nodes.compactMap { if case let .now(every) = $0.operation { every } else { nil } })
        sources = nodes.reduce(into: [:]) { if case let .source(name, every) = $1.operation { $0[name] = min($0[name] ?? every, every) } }

        var hashes: [String] = []
        for node in nodes {
            let work = switch node.operation {
            case let .constant(value): value.exact
            // Its number only follows from the order things are written in.
            case .walk: "walk"
            default: "\(node.operation)"
            }
            let scope = node.each.map { "@\(hashes[$0])" } ?? ""
            hashes.append(digest("\(work)\(scope)(\(node.inputs.map { hashes[$0] }.joined(separator: ",")))"))
        }
        let shown = outputs.sorted { $0.key < $1.key }.map { "\($0.key)=\(hashes[$0.value])" }
        let kept = slots.sorted { $0.key < $1.key }.map { "\($0.key)>\(hashes[$0.value.next])" }
        let carried = walks.map { "\(hashes[$0.key])>\($0.value.nexts.map { hashes[$0] }.joined(separator: ","))" }.sorted()
        fingerprint = String(digest((shown + ["|"] + kept + (carried.isEmpty ? [] : ["|"] + carried)).joined(separator: ";")).prefix(12))
    }

    /// How many lists deep a node is.
    func depth(_ each: NodeID?) -> Int {
        var depth = 0, each = each
        while let list = each { (depth, each) = (depth + 1, nodes[list].each) }
        return depth
    }
}

/// The places a program can show something.
public enum Surface {
    /// What an item shows in the menu bar itself.
    public static let bar = "bar."
    /// What opens when that item is clicked.
    public static let menu = "menu."
    /// What is told with a notification, for as long as it is due.
    public static let notify = "notify."
}

func digest(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}
