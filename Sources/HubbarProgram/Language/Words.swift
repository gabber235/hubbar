/// The words of the language. `hubbarctl learn` prints this same table, so what an agent reads can't
/// drift from what is accepted.
public struct Word: Sendable {
    public let name: String
    public let usage: String
    public let meaning: String
    /// Nil when it takes any.
    let options: Set<String>?
    let build: @Sendable (inout Call) throws -> NodeID

    init(_ name: String, _ usage: String, _ meaning: String, options: Set<String>? = [], build: @escaping @Sendable (inout Call) throws -> NodeID) {
        self.name = name
        self.usage = usage
        self.meaning = meaning
        self.options = options
        self.build = build
    }

    static let named = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
    public static let all = outside + memory + numbers + conditions + lists + views

    // MARK: What comes in

    private static let outside: [Word] = [
        Word("source", "source(\"machines\", every: 10s)", "The latest reply of a connection. Asking is hubbar's job; `hubbarctl connections` lists what there is.", options: ["every"]) { call in
            let every = try call.seconds("every", atLeast: 1)
            return try call.add(.source(call.literalText(0), every: every), [], .reply, count: 1)
        },
        Word("arrived", "arrived(reply)", "Whether that source replied in this very moment.") { call in try call.add(.arrived(call.source()), [], .flag, count: 1) },
        Word("replied", "replied(reply)", "When that source last replied, in seconds. now(every: 1m) - replied(x) is how old it is.") { call in try call.add(.replied(call.source()), [], .number, count: 1) },
        Word("now", "now(every: 1s)", "The time in seconds, standing still between steps of every:. The program is worked out again at each step, so choose the longest that will do.", options: ["every"]) { call in
            let every = try call.seconds("every", atLeast: 1)
            return try call.add(.now(every: every), [], .number, count: 0)
        },
        read("number", .number, "A number in a reply. Also takes a number written as text, like \"2450\"."),
        read("text", .text, "Text in a reply."),
        read("flag", .flag, "True or false in a reply."),
        Word("pressed", "pressed(\"pin\", name)", "Whether a button with that press was pressed in this moment. The name is optional.") { call in
            let about = try call.subject()
            return try call.add(.pressed(call.literalText(0)), about, .flag, count: 1 + about.count)
        },
        Word("waiting", "waiting(\"restart\", name)", "Whether what that button asked for is still being done. The name is optional.") { call in
            let about = try call.subject()
            return try call.add(.waiting(call.literalText(0)), about, .flag, count: 1 + about.count)
        },
        Word("answer", "answer(\"restart\", name)", "What came of the last request of that button, as a reply: missing until it was asked and done, failed with the reason when it did not work.") { call in
            let about = try call.subject()
            return try call.add(.answer(call.literalText(0)), about, .reply, count: 1 + about.count)
        },
        Word("hour", "hour(time)", "The hour of the day a time falls in, from 0 to 23, in the person's time zone.") { call in try call.add(.clock(.hour), [call.node(0, .number)], .number, count: 1) },
        Word("weekday", "weekday(time)", "The day of the week a time falls on, from 1 for Monday to 7 for Sunday.") { call in try call.add(.clock(.weekday), [call.node(0, .number)], .number, count: 1) },
        Word("midnight", "midnight(time)", "When the day a time falls on began, in seconds.") { call in try call.add(.clock(.midnight), [call.node(0, .number)], .number, count: 1) },
        Word("menu_open", "menu_open(\"machines\")", "Whether the menu under that item, shown as menu.machines, is open now. Such as to stand still while the person looks, or to do more only then.") { call in
            try call.add(.menuOpen(call.literalText(0)), [], .flag, count: 1)
        },
        Word("about", "about(\"pin\")", "What the pressed button was about. Missing when it was not pressed now.") { call in try call.add(.about(call.literalText(0)), [], .text, count: 1) },
    ]

    private static func read(_ name: String, _ kind: Value.Kind, _ meaning: String) -> Word {
        Word(name, "\(name)(reply, \"a.b\")", meaning) { call in
            try call.add(.read(path: call.literalText(1), as: kind), [call.node(0, .reply)], kind, count: 2)
        }
    }

    // MARK: Memory

    private static let memory: [Word] = [
        Word("previous", "previous(\"slot\", starting: 0)", "What a slot kept in the moment before, or starting when it kept nothing yet. In a for each entry has its own. Pair it with: keep \"slot\" = next", options: ["starting"]) { call in
            guard let starting = try call.optionNode("starting") else { throw ProgramError("previous needs starting:", word: "previous") }
            try call.expect(count: 1)
            return try call.graph.previous(call.literalText(0), starting: starting)
        },
        Word("history", "history(\"memory\", memory, over: 30m, every: 30s)", "The readings of a number over time, the last of each every:. Needs a name of its own. In a for each entry has its own.", options: ["over", "every"]) { call in
            let over = try call.seconds("over", atLeast: 1), every = try call.seconds("every", atLeast: 1)
            guard over / every <= 1000 else { throw ProgramError("history holds at most 1000 readings, this asks for \(plain((over / every).rounded())). Use a longer every:", word: "history") }
            try call.expect(count: 2)
            return try call.graph.history(call.literalText(0), of: call.node(1, .number), over: over, every: every)
        },
    ]

    // MARK: Numbers

    private static let numbers: [Word] = [
        arithmetic(.plus, "Sum, or two texts joined."),
        arithmetic(.minus, "Difference."),
        arithmetic(.times, "Product."),
        arithmetic(.over, "Quotient. Dividing by zero fails."),
        Word("round", "round(x, 1)", "To so many decimals; none when left out.") { call in
            let digits = call.arguments.count > 1 ? try call.literalNumber(1) : 0
            guard (0 ... 6).contains(digits) else { throw ProgramError("round takes 0 to 6 decimals", word: "round") }
            return try call.add(.round(digits: Int(digits)), [call.node(0, .number)], .number, count: call.arguments.count > 1 ? 2 : 1)
        },
        Word("floor", "floor(x)", "The whole number at or below x.") { call in try call.add(.floor, [call.node(0, .number)], .number, count: 1) },
        Word("draw", "draw(day, name)", "A number from 0 up to 1 that looks random, and is the same whenever the values are. To pick at random in a forecast, give it what tells one draw from another.") { call in
            guard !call.arguments.isEmpty else { throw ProgramError("draw needs a value that tells this draw from another", word: "draw") }
            let values = try call.arguments.indices.map { try call.node($0) }
            guard values.allSatisfy({ [.number, .text, .flag].contains(call.graph.kind($0)) }) else { throw ProgramError("draw takes numbers and texts", word: "draw") }
            return try call.add(.draw, values, .number, count: values.count)
        },
        Word("quantile", "quantile(rows, \"left\", 0.8)", "The number that this share of a field is at or below; 0.5 is the middle.") { call in
            let share = try call.literalNumber(2)
            guard (0 ... 1).contains(share) else { throw ProgramError("quantile takes a share from 0 to 1", word: "quantile") }
            return try call.add(.quantile(share, field: call.field(.number).name), [call.node(0)], .number, count: 3)
        },
        reduction(.least, "The lowest number."),
        reduction(.most, "The highest number."),
        reduction(.sum, "All numbers added."),
        reduction(.average, "The average."),
        reduction(.middle, "The middle one when they are put in order."),
        reduction(.first, "The first, so the oldest of a history."),
        reduction(.last, "The last, so the newest of a history."),
        Word("trend", "trend(history)", "How fast a history rises per second, as the straight line that fits best. Below zero when it falls.") { call in
            try call.add(.reduce(.trend, field: nil), [call.node(0, .series)], .number, count: 1)
        },
    ]

    private static func arithmetic(_ operation: Operation.Arithmetic, _ meaning: String) -> Word {
        Word(operation.rawValue, "a \(operation.rawValue) b", meaning) { call in
            let (left, right) = try (call.node(0), call.node(1))
            let kind = call.graph.kind(left)
            guard kind == call.graph.kind(right), kind == .number || (kind == .text && operation == .plus) else {
                throw ProgramError("can't work out \(kind.name) \(operation.rawValue) \(call.graph.kind(right).name)")
            }
            // Joined literals stay literals, so a function can put a slot's name together.
            if case let .text(a)? = call.graph.constant(left), case let .text(b)? = call.graph.constant(right) { return try call.graph.constant(.text(a + b)) }
            return try call.add(.arithmetic(operation), [left, right], kind, count: 2)
        }
    }

    private static func reduction(_ reduction: Operation.Reduction, _ meaning: String) -> Word {
        let name = reduction.rawValue
        return Word(name, "\(name)([a, b]) or \(name)(history) or \(name)(rows, \"field\")", meaning + " Skips what is missing, and fails when one failed.") { call in
            if case .list? = call.arguments.first { return try call.add(.reduce(reduction, field: nil), call.nodes(0, .number), .number, count: 1) }
            if call.arguments.count == 1 { return try call.add(.reduce(reduction, field: nil), [call.node(0, .series)], .number, count: 1) }
            return try call.add(.reduce(reduction, field: call.field(.number).name), [call.node(0)], .number, count: 2)
        }
    }

    // MARK: Conditions

    private static let conditions: [Word] = [
        compare(.equal), compare(.unequal), compare(.less), compare(.atMost), compare(.more), compare(.atLeast),
        Word("and", "a and b", "True when both are; false as soon as one is false.") { call in try call.add(.and, [call.node(0, .flag), call.node(1, .flag)], .flag, count: 2) },
        Word("or", "a or b", "True as soon as one is.") { call in try call.add(.or, [call.node(0, .flag), call.node(1, .flag)], .flag, count: 2) },
        Word("not", "not a", "The opposite.") { call in try call.add(.not, [call.node(0, .flag)], .flag, count: 1) },
        Word("known", "known(x)", "Whether x has a value: neither missing nor failed. Always answers.") { call in try call.add(.isKnown, [call.node(0)], .flag, count: 1) },
        Word("missing", "missing(x)", "Whether x was not reported. Always answers.") { call in try call.add(.isMissing, [call.node(0)], .flag, count: 1) },
        Word("failed", "failed(x)", "Whether x could not be read. Always answers.") { call in try call.add(.isFailed, [call.node(0)], .flag, count: 1) },
        Word("reason", "reason(x)", "Why x is missing or failed, as text to show. Missing itself when nothing is wrong with x.") { call in try call.add(.reason, [call.node(0)], .text, count: 1) },
    ]

    private static func compare(_ comparison: Operation.Comparison) -> Word {
        Word(comparison.rawValue, "a \(comparison.rawValue) b", "Compares two values of one kind.") { call in
            let (left, right) = try (call.node(0), call.node(1))
            let kinds = (call.graph.kind(left), call.graph.kind(right))
            let any = comparison == .equal || comparison == .unequal
            guard kinds.0 == kinds.1, kinds.0 == .number || (any && (kinds.0 == .text || kinds.0 == .flag)) else {
                throw ProgramError("can't compare \(kinds.0.name) \(comparison.rawValue) \(kinds.1.name)")
            }
            return try call.add(.compare(comparison), [left, right], .flag, count: 2)
        }
    }

    // MARK: Lists

    private static let lists: [Word] = [
        Word("list", "list(reply, \"disks\", by: \"mount\")", "A list or object inside a reply, for a for to go over. by: names each entry of a plain list by one of its fields, so it keeps its memory when the order changes.", options: ["by"]) { call in
            var by: String?
            if let value = try call.option("by") {
                guard case let .text(field) = value else { throw ProgramError("by: is the name of a field", word: "list") }
                by = field
            }
            return try call.add(.entries(path: call.literalText(1), by: by), [call.node(0, .reply)], .entries, count: 2)
        },
        Word("steps", "steps(24)", "So many rows with their number from 0 as index, for a for to count with.") { call in
            let count = try call.literalNumber(0)
            guard count >= 1, count <= Double(Runtime.mostEntries), count == count.rounded() else { throw ProgramError("steps takes a whole number from 1 to \(Runtime.mostEntries)", word: "steps") }
            return try call.add(.steps(Int(count)), [], .rows(["index": .number]), count: 1)
        },
        Word("at", "at(rows, 3, \"used\")", "A field of the row at that place, counted from 0. Missing past the end.") { call in
            guard call.arguments.count == 3 else { throw ProgramError("at takes rows, a place and a field", word: "at") }
            let field = try call.field(rows: 0, named: 2)
            return try call.add(.at(field.name), [call.node(0), call.node(1, .number)], field.kind, count: 3)
        },
        Word("has", "has(\"name\", list)", "Whether a list, reply or rows has an entry with this name.") { call in
            let list = try call.graph.collection(call.node(1))
            return try call.add(.has, [call.node(0, .text), list], .flag, count: 2)
        },
        Word("count", "count(list)", "How many entries, rows or readings there are.") { call in
            let list = try call.node(0)
            return try call.add(.count, [call.graph.kind(list) == .series ? list : call.graph.collection(list)], .number, count: 1)
        },
        Word("highest", "highest(rows, \"score\")", "The name of the row with the highest known score; the first wins a tie.") { call in
            try call.add(.highest(call.field(.number).name), [call.node(0)], .text, count: 2)
        },
        Word("pick", "pick(name, rows, \"memory\")", "A field of the row with that name. Without a field all of it: let one = pick(name, rows), then one.memory. Of a reply it is the part with that name, to read on from.") { call in
            if call.arguments.count == 2 { return try call.add(.entry, [call.node(0, .text), call.graph.collection(call.node(1))], .reply, count: 2) }
            let field = try call.field(rows: 1)
            return try call.add(.pick(field.name), [call.node(0, .text), call.node(1)], field.kind, count: 3)
        },
        Word("sorted", "sorted(rows, \"score\", first: \"highest\")", "The rows in order of a number, \"highest\" or \"lowest\" first.", options: ["first"]) { call in
            let order = try call.choice("first", ["highest", "lowest"]) ?? "highest"
            return try call.add(.rank(call.field(.number).name, highestFirst: order == "highest"), [call.node(0)], call.graph.kind(call.node(0)), count: 2)
        },
        Word("only", "only(rows, \"busy\")", "The rows for which a true or false field is true.") { call in
            try call.add(.only(call.field(.flag).name), [call.node(0)], call.graph.kind(call.node(0)), count: 2)
        },
        Word("top", "top(rows, 3)", "At most so many rows, from the first.") { call in
            guard case .rows = try call.graph.kind(call.node(0)) else { throw ProgramError("top takes rows", word: "top") }
            let count = try call.literalNumber(1)
            guard count >= 1, count <= 500, count == count.rounded() else { throw ProgramError("top takes a whole number from 1 to 500", word: "top") }
            return try call.add(.limit(Int(count)), [call.node(0)], call.graph.kind(call.node(0)), count: 2)
        },
    ]

    // MARK: Views

    private static let tones = "tone: is \(View.Tone.named.map(\.key).joined(separator: ", ")) or a color such as #3A7BD5, and can be worked out."

    private static let views: [Word] = [
        Word("label", "label(\"{} at {0}%\", name, x, tone: \"warning\", style: \"small\")", "Text. {} takes a value, {0} a whole number, {1} one decimal, {2} two, {duration} seconds as 2h 10m, {bytes} a size, and {clock} {weekday} {date} a time as 09:30, Tue, 4 Mar. style: is \(View.Style.allCases.map(\.rawValue).joined(separator: ", ")). \(tones)", options: ["tone", "style"]) { call in
            let style = try call.choice("style", View.Style.allCases.map(\.rawValue)).flatMap(View.Style.init) ?? .body
            return try call.graph.add(.label(style), [call.format(from: 0), call.tone()], kind: .view)
        },
        Word("words", "words(\"{0}% of {}\", x, name)", "The text a label would have, to give to a message, a button or another label.") { call in try call.format(from: 0) },
        Word("icon", "icon(\"cpu\", tone: \"quiet\")", "An SF Symbol by its name. \(tones)", options: ["tone"]) { call in try call.add(.icon, [call.node(0, .text), call.tone()], .view, count: 1) },
        Word("drawing", "drawing(\"M4 18L12 6L20 18Z\", size: 24, says: \"Up\")", "A shape of your own in one color, such as a logo: the d of a path in an SVG. size: is the square it was drawn on, the last number of its viewBox, usually 24. Lines inside lines make holes. says: is what it is called for who can't see it, and height: how high it is in points, usually that of text. Shapes you use more often go well in a library. \(tones)", options: ["size", "says", "height", "tone"]) { call in
            let drawing = try Drawing(path: call.literalText(0), size: call.points("size") ?? 24, height: call.points("height"))
            let says = try call.optionNode("says", .text) ?? call.graph.constant(.text(""))
            return try call.add(.drawing(drawing), [says, call.tone()], .view, count: 1)
        },
        meter("gauge", .bar, "A bar from 0 to 100."),
        meter("ring", .ring, "The same as a small ring, which fits the menu bar."),
        Word("chart", "chart(history) or chart(rows, \"used\")", "The line of a history, or of a field from the first row to the last. \(tones)", options: ["tone"]) { call in
            if call.arguments.count == 2 { return try call.add(.chartRows(call.field(.number).name), [call.node(0), call.tone()], .view, count: 2) }
            return try call.add(.chart, [call.node(0, .series), call.tone()], .view, count: 1)
        },
        Word("bars", "bars(rows, \"used\", names: \"day\", level: average)", "A column for each row, named after it or by a text field, names:. The last stands out as now. level: is a line to compare them with. For days ahead, done: is what the first has had already, drawn solid under it. \(tones)", options: ["tone", "level", "done", "names"]) { call in
            let level = try call.optionNode("level", .number), done = try call.optionNode("done", .number)
            return try call.add(.bars(call.field(.number).name, names: call.naming(), level: level != nil, done: done != nil), [call.node(0), call.tone()] + [level, done].compactMap(\.self), .view, count: 2)
        },
        Word("timeline", "timeline(rows, \"cost\", from: clock - 90m, to: clock, of: highest)", "A block for each row, from its time in the field start to that in end, across the time between from: and to:. Each is as high as its field says, against of: or else the highest. Without a field all are as high as the line, such as for when something ran. Two over each other, the larger first, show what part of it was something else. \(tones)", options: ["from", "to", "of", "tone"]) { call in
            guard case let .rows(fields) = try call.graph.kind(call.node(0)), fields["start"] == .number, fields["end"] == .number else { throw ProgramError("timeline takes rows that give start: and end:, both a time", word: "timeline") }
            guard let from = try call.optionNode("from", .number), let to = try call.optionNode("to", .number) else { throw ProgramError("timeline needs from: and to:, the times at both ends", word: "timeline") }
            let field = call.arguments.count == 2 ? try call.field(.number).name : nil, of = try call.optionNode("of", .number)
            return try call.add(.timeline(field, of: of != nil), [call.node(0), call.tone(), from, to] + [of].compactMap(\.self), .view, count: field == nil ? 1 : 2)
        },
        Word("parts", "parts(rows, \"dollars\", names: \"model\")", "One bar made of all rows, each with its share and under it its name, or a text field, names:.", options: ["names"]) { call in try call.add(.parts(call.field(.number).name, names: call.naming()), [call.node(0)], .view, count: 2) },
        stack(.row, "Views beside each other."),
        stack(.column, "Views under each other. One that can't be worked out shows its trouble in place."),
        stack(.columns, "Views beside each other, equally wide."),
        Word("grid", "grid([a, b, c, d], across: 2)", "So many views beside each other, and the rest in rows under them, all in line.", options: ["across"]) { call in
            guard case let .number(across)? = try call.option("across"), across >= 1, across <= 12, across == across.rounded() else { throw ProgramError("grid needs across: from 1 to 12", word: "grid") }
            return try call.add(.grid(across: Int(across)), call.nodes(0, .view), .view, count: 1)
        },
        Word("shape", "shape(\"capsule\", tone: \"warning\")", "A filled \(View.Form.allCases.map(\.rawValue).joined(separator: ", ")). It takes the room it gets: that of what lies on it in over([shape, view]), or what sized gives. \(tones)", options: ["tone"]) { call in
            let name = try call.literalText(0)
            guard let form = View.Form(rawValue: name) else { throw ProgramError("there is no shape \"\(name)\". There is: \(View.Form.allCases.map(\.rawValue).joined(separator: " "))", word: "shape") }
            return try call.add(.shape(form), [call.tone()], .view, count: 1)
        },
        Word("padded", "padded(view, 6)", "A view with so many points of room around it.") { call in
            let points = try call.literalNumber(1)
            guard points >= 0, points <= 200 else { throw ProgramError("padded takes 0 to 200 points", word: "padded") }
            return try call.add(.padded(points), [call.node(0, .view)], .view, count: 2)
        },
        Word("over", "over([back, front])", "Views on top of each other, the first at the back.") { call in try call.add(.over, call.nodes(0, .view), .view, count: 1) },
        Word("fits", "fits([wide, narrow], within: 120)", "The first of these views that fits in the room there is, or in within: points, which the menu bar needs; the last when none does.", options: ["within"]) { call in
            try call.add(.fits(within: call.points("within")), call.nodes(0, .view), .view, count: 1)
        },
        Word("sized", "sized(view, width: 80, height: 20)", "A view with a fixed width or height in points.", options: ["width", "height"]) { call in
            let width = try call.points("width"), height = try call.points("height")
            guard width != nil || height != nil else { throw ProgramError("sized needs width: or height:", word: "sized") }
            return try call.add(.sized(width: width, height: height), [call.node(0, .view)], .view, count: 1)
        },
        Word("hover", "hover(view, detail)", "A view in a menu that opens another beside it while the pointer rests on it.") { call in try call.add(.hover, [call.node(0, .view), call.node(1, .view)], .view, count: 2) },
        Word("message", "message(\"Disk is full\", \"On {}\", when: used > 95)", "Something to tell with a notification: show \"notify.disk\" = message(...). It is told once when when: becomes true, and again only after it was false.", options: ["when"]) { call in
            guard let when = try call.optionNode("when", .flag) else { throw ProgramError("message needs when:", word: "message") }
            return try call.add(.message, [call.node(0, .text), call.node(1, .text), when], .message, count: 2)
        },
        Word("spacer", "spacer()", "Takes the room that is left in a row, so what follows sits at the far side.") { call in try call.add(.fixed(.spacer), [], .view, count: 0) },
        Word("divider", "divider()", "A thin line.") { call in try call.add(.fixed(.divider), [], .view, count: 0) },
        Word("hidden", "hidden(\"why\")", "Shows nothing, on purpose, and says why.") { call in try call.add(.fixed(.hidden(call.literalText(0))), [], .view, count: 1) },
        Word("card", "card([a, b], active: name == shown)", "Views on a plate, which can stand out.", options: ["active"]) { call in
            let active = try call.optionNode("active", .flag) ?? call.graph.constant(.flag(false))
            return try call.add(.card, [active] + call.nodes(0, .view), .view, count: 1)
        },
        Word("views", "views(rows, \"card\", as: \"columns\", gap: 4)", "The views a for gave. as: is column, which is usual, row or columns. gap: and align: are as for those.", options: ["as", "gap", "align"]) { call in
            let axis = try call.choice("as", View.Axis.allCases.map(\.rawValue)).flatMap(View.Axis.init) ?? .column
            return try call.add(.rowViews(call.field(.view).name, axis, gap: call.points("gap", atLeast: 0), align: call.align()), [call.node(0)], .view, count: 2)
        },
        Word("button", "button(\"Pin\", press: \"pin\", about: name, asks: request(...))", "A button. pressed(\"pin\") is true in the moment it is pressed. With a view in place of the text, all of that view can be pressed.", options: ["press", "about", "asks"]) { call in
            guard case let .text(press)? = try call.option("press") else { throw ProgramError("button needs press: with a name", word: "button") }
            let about = try call.optionNode("about", .text), asks = try call.optionNode("asks", .request)
            let face = try call.node(0)
            guard [.text, .view].contains(call.graph.kind(face)) else { throw ProgramError("button takes a text or a view", word: "button") }
            let inputs = [face, about, asks].compactMap(\.self)
            return try call.add(.button(press: press, about: about != nil, asks: asks != nil), inputs, .view, count: 1)
        },
        Word("request", "request(\"machine.restart\", machine: name)", "Asks for something to be done outside, for a button's asks:. Only a press does it, and only when the person allowed this program that action; `hubbarctl actions` lists them. Follow it with waiting and answer.", options: nil) { call in
            let names = call.options.keys.sorted()
            let values = try names.compactMap { try call.optionNode($0, .text) }
            return try call.add(.request(call.literalText(0), arguments: names), values, .request, count: 1)
        },
    ]

    private static func stack(_ axis: View.Axis, _ meaning: String) -> Word {
        Word(axis.rawValue, "\(axis.rawValue)([a, b], gap: 4, align: \"center\")", meaning + " gap: is the room between them in points, and align: start, center or end; both have a usual value.", options: ["gap", "align"]) { call in
            try call.add(.stack(axis, gap: call.points("gap", atLeast: 0), align: call.align()), call.nodes(0, .view), .view, count: 1)
        }
    }

    private static func meter(_ name: String, _ shape: View.Shape, _ meaning: String) -> Word {
        Word(name, "\(name)(percent, mark: usual, then: expected, tone: \"warning\")", meaning + " mark: is a tick to compare it with, and then: how far it is expected to come, drawn softer; each is left out while it is missing. \(tones)", options: ["tone", "mark", "then"]) { call in
            let mark = try call.optionNode("mark", .number), then = try call.optionNode("then", .number)
            return try call.add(.meter(shape, mark: mark != nil, then: then != nil), [call.node(0, .number), call.tone()] + [mark, then].compactMap(\.self), .view, count: 1)
        }
    }
}

/// One use of a word, with what it was given.
struct Call {
    var graph: GraphBuilder
    let word: String
    let arguments: [Term]
    let options: [String: Term]

    /// Looks a word up, checks what it is given, and adds what it means to the graph.
    static func apply(_ name: String, _ arguments: [Term], options: [String: Term], to graph: inout GraphBuilder, functions: [String]) throws -> NodeID {
        guard let word = Word.named[name] else {
            let all = Word.all.map(\.name).filter { $0.first?.isLetter == true } + functions
            let near = all.filter { $0.contains(name) || name.contains($0) }
            throw ProgramError("there is no \"\(name)\". \(near.isEmpty ? "Known" : "Did you mean"): \((near.isEmpty ? all : near).joined(separator: " "))")
        }
        if let allowed = word.options, let unknown = options.keys.filter({ !allowed.contains($0) }).min() { throw ProgramError("\(name) takes no \(unknown):", word: name) }
        var call = Call(graph: graph, word: name, arguments: arguments, options: options)
        // Hands the graph over for the call, since holding it twice would copy it for every word.
        graph = GraphBuilder()
        defer { graph = call.graph }
        return try word.build(&call)
    }

    func expect(count: Int) throws { guard arguments.count == count else { throw misuse("takes \(count) values, got \(arguments.count)") } }

    mutating func add(_ operation: Operation, _ inputs: [NodeID], _ kind: Value.Kind, count: Int) throws -> NodeID {
        try expect(count: count)
        return try graph.add(operation, inputs, kind: kind)
    }

    func node(_ index: Int, _ kind: Value.Kind? = nil) throws -> NodeID {
        guard arguments.indices.contains(index) else { throw misuse("needs value \(index + 1)") }
        return try node(arguments[index], kind)
    }

    private func node(_ term: Term, _ kind: Value.Kind?) throws -> NodeID {
        guard case let .node(id) = term else { throw misuse("got a list or a row where one value goes") }
        if let kind, graph.kind(id) != kind { throw misuse("got a \(graph.kind(id).name), expected a \(kind.name)") }
        return id
    }

    func nodes(_ index: Int, _ kind: Value.Kind) throws -> [NodeID] {
        guard arguments.indices.contains(index), case let .list(terms) = arguments[index] else { throw misuse("needs values between [ and ]") }
        guard !terms.isEmpty else { throw misuse("got an empty list" + (kind == .view ? "; to show nothing, use hidden(\"why\")" : "")) }
        return try terms.map { try node($0, kind) }
    }

    /// What a button is about, when a word is given that after the press.
    func subject() throws -> [NodeID] { arguments.count > 1 ? [try node(1, .text)] : [] }

    func align() throws -> View.Align? { try choice("align", View.Align.allCases.map(\.rawValue)).flatMap(View.Align.init) }

    func points(_ name: String, atLeast least: Double = 1) throws -> Double? {
        guard let value = try option(name) else { return nil }
        guard case let .number(points) = value, points >= least, points <= 2000 else { throw misuse("needs \(name): from \(plain(least)) to 2000 points") }
        return points
    }

    func source() throws -> String {
        guard let source = try graph.source(node(0)) else { throw misuse("needs a source itself, not something read from it") }
        return source
    }

    func literalText(_ index: Int) throws -> String {
        guard case let .text(text)? = graph.constant(try node(index)) else { throw misuse("needs a fixed text as value \(index + 1)") }
        return text
    }

    func literalNumber(_ index: Int) throws -> Double {
        guard case let .number(number)? = graph.constant(try node(index)) else { throw misuse("needs a fixed number as value \(index + 1)") }
        return number
    }

    func option(_ name: String) throws -> Value? {
        guard let term = options[name] else { return nil }
        guard let value = graph.constant(try node(term, nil)) else { throw misuse("needs a fixed \(name):") }
        return value
    }

    func optionNode(_ name: String, _ kind: Value.Kind? = nil) throws -> NodeID? { try options[name].map { try node($0, kind) } }

    func seconds(_ name: String, atLeast least: Double) throws -> Double {
        guard case let .number(seconds)? = try option(name), seconds >= least else { throw misuse("needs \(name): of \(plain(least)) second or longer, like 10s or 5m") }
        return seconds
    }

    func choice(_ name: String, _ allowed: [String]) throws -> String? {
        guard let value = try option(name) else { return nil }
        guard case let .text(text) = value, allowed.contains(text) else { throw misuse("has no \(name): \(value). There is: \(allowed.joined(separator: " "))") }
        return text
    }

    /// The field named after the rows at `rows`, and its kind.
    func field(_ kind: Value.Kind? = nil, rows: Int = 0, named: Int? = nil) throws -> (name: String, kind: Value.Kind) {
        guard case let .rows(fields) = graph.kind(try node(rows)) else { throw misuse("needs rows from a for or a table") }
        let name = try literalText(named ?? rows + 1)
        guard let found = fields[name] else { throw misuse("has no field \"\(name)\". Fields: \(fields.keys.sorted().joined(separator: " "))") }
        if let kind, found != kind { throw misuse("needs a field that is a \(kind.name), \"\(name)\" is a \(found.name)") }
        return (name, found)
    }

    /// The text field that names each row, when the word says one.
    func naming() throws -> String? {
        guard let names = try option("names") else { return nil }
        guard case let .text(field) = names, case let .rows(fields) = graph.kind(try node(0)), fields[field] == .text else { throw misuse("needs names: to be a field that is a text") }
        return field
    }

    mutating func tone() throws -> NodeID {
        guard let tone = try optionNode("tone", .text) else { return try graph.constant(.text(View.Tone.normal.name)) }
        if case let .text(name)? = graph.constant(tone), View.Tone(name) == nil {
            throw misuse("has no tone \"\(name)\". Tones: \(View.Tone.named.map(\.key).joined(separator: " ")), or a color such as #3A7BD5")
        }
        return tone
    }

    mutating func format(from index: Int) throws -> NodeID {
        let template = Template(try literalText(index))
        let values = try arguments.indices.dropFirst(index + 1).map { try node($0) }
        guard template.holes.count == values.count else { throw misuse("has \(template.holes.count) holes in \"\(template.text)\" and \(values.count) values") }
        for (hole, value) in zip(template.holes, values) where graph.kind(value) != .number && (hole != .value || graph.kind(value) != .text) {
            throw misuse("can't write a \(graph.kind(value).name) in \(hole.rawValue)")
        }
        return try graph.add(.format(template), values, kind: .text)
    }

    private func misuse(_ problem: String) -> ProgramError { ProgramError("\(word) \(problem)", word: word) }
}
