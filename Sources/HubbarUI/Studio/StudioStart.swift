import HubbarCore
import SwiftUI

/// What an empty studio shows: three starting points, each set up with one click, and how to
/// start empty instead.
struct StudioStartView: View {
    let thisMac: String
    let setUp: (StartingPoint) -> Void
    let startEmpty: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Text("What do you want to keep an eye on?")
                    .font(.system(size: 26, weight: .bold))
                Text("Pick a starting point. It sets up the sources, a budget and a menu bar item, all on this canvas, so you can see how they fit together and change anything after.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 680, alignment: .leading)
            }
            HStack(alignment: .top, spacing: 14) {
                ForEach(StartingPoint.allCases) { point in
                    card(point)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 24) {
                Button(action: startEmpty) {
                    Text("**Start empty** and add things with ⌘N")
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close this and start from an empty canvas")
                Text("**Hover anything** to see what it does")
                Text("**⌘K** finds and does anything")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: 840)
        .padding(32)
    }

    private func card(_ point: StartingPoint) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(point.title)
                .font(.headline)
            Text(point.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(point.chain(thisMac: thisMac).enumerated()), id: \.offset) { _, link in
                    switch link {
                    case let .box(title, role):
                        HStack {
                            Text(title).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(role).foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                    case let .joint(words):
                        Text(words)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 10)
                    }
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Spacer(minLength: 0)
            HStack {
                Text(point.needs)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                if point == .aiSubscriptions {
                    Button("Set up") { setUp(point) }
                        .buttonStyle(.borderedProminent)
                        .help("Make \(point.title.lowercased()) on the canvas")
                } else {
                    Button("Set up") { setUp(point) }
                        .buttonStyle(.bordered)
                        .help("Make \(point.title.lowercased()) on the canvas")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .findable("start:\(point)")
        .studioPanel()
    }
}

/// One line of a starting point's picture: a box it makes, or the words between two boxes.
enum StartingPointLink: Equatable {
    case box(String, String)
    case joint(String)
}

extension StartingPoint {
    var title: String {
        switch self {
        case .aiSubscriptions: "AI subscriptions"
        case .machines: "Machines"
        case .credits: "Pay as you go credits"
        }
    }

    var summary: String {
        switch self {
        case .aiSubscriptions: "Claude, Codex or Gemini accounts, through a CLIProxy hub or the Antigravity CLI. See if they last to the reset."
        case .machines: "CPU, memory and disk of your Macs and Linux boxes, through the small hubbar-node helper."
        case .credits: "OpenRouter, Anthropic or OpenAI balances: daily spend and how long the money lasts."
        }
    }

    /// What the person still has to fill in after setting it up.
    var needs: String {
        switch self {
        case .aiSubscriptions: "Needs your hub's address"
        case .machines: "Starts with this Mac"
        case .credits: "Needs an API key"
        }
    }

    /// The boxes it makes, in the order they feed each other.
    func chain(thisMac: String) -> [StartingPointLink] {
        switch self {
        case .aiSubscriptions:
            [.box("CLIProxy Hub", "source"), .joint("feeds"), .box("Claude budget", "in order"), .joint("shown in"), .box("Menu bar: Claude", "menu")]
        case .machines:
            [.box(thisMac, "this Mac"), .box("More machines", "add later"), .joint("shown in"), .box("Menu bar: CPU and memory", "menu")]
        case .credits:
            [.box("OpenRouter", "source"), .joint("shown in"), .box("Menu bar: balance", "menu")]
        }
    }
}

extension InfiniteCanvasStudio {
    /// Whether nothing is set up yet: no source and no budget.
    var isEmptyStudio: Bool {
        content.sources.isEmpty && configuredBudgets.isEmpty
    }

    /// Whether the starting points show over the canvas.
    var showsStart: Bool {
        isEmptyStudio && !startDismissed
    }

    /// Makes a starting point's sources, budget and menu bar item, then opens its first source,
    /// since that is where the person fills in what it still needs.
    func start(_ point: StartingPoint) {
        let setup = point.setUp(on: layout, thisMac: thisMac)
        for source in setup.sources {
            _ = actions.upsertSource?(source, [:])
        }
        if !setup.budgets.isEmpty {
            editor.notice = actions.replaceBudgets?(configuredBudgets + setup.budgets)
        }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
            layout = setup.layout
            startDismissed = true
            selection = setup.sources.first.map { .source($0.id) }
        }
    }
}
