import HubbarCore
import SwiftUI

/// What an empty studio shows: three starting points, each set up with one click, and how to
/// start empty instead.
struct StudioStartView: View {
    let thisMac: String
    let setUp: (StartingPoint) -> Void
    let startEmpty: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("What do you want to keep an eye on?").font(Scale.hero).accessibilityAddTraits(.isHeader)
                Text("One click sets it up. You can change everything after.").font(Scale.body).foregroundStyle(Palette.caption)
            }
            HStack(alignment: .top, spacing: 14) {
                ForEach(StartingPoint.allCases) { card($0) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Button("Start empty", action: startEmpty)
                .buttonStyle(.studio(.quiet))
                .padding(.leading, -8)
                .help("Start from an empty canvas")
        }
        .frame(maxWidth: 880)
        .padding(32)
        .environment(\.rowsAcross, 1)
    }

    private func card(_ point: StartingPoint) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Tile(face: .symbol(point.symbol), size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(point.title).font(Scale.compact)
                Text(point.summary).font(Scale.body).foregroundStyle(Palette.caption).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(point.chain(thisMac: thisMac).enumerated()), id: \.offset) { index, box in
                    if index > 0 { Capsule().fill(Palette.used).frame(width: 2.5, height: 10).padding(.leading, 20) }
                    HStack(spacing: 8) {
                        Image(systemName: box.symbol).frame(width: 18).foregroundStyle(Palette.caption)
                        Text(box.title).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(Scale.body)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Ground.well, in: Corner.shape(8))
                    .outline(Corner.shape(8).strokeBorder(Ground.edge))
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                Note(point.needs)
                Button("Set up") { setUp(point) }
                    .buttonStyle(.studio(point == .aiSubscriptions ? .primary : .plain, fills: true))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardFace()
        .findable("start:\(point)")
    }
}

/// One box of a starting point's picture.
struct StartingPointBox: Equatable {
    let title: String
    let symbol: String
}

extension StartingPoint {
    var title: String {
        switch self {
        case .aiSubscriptions: "AI subscriptions"
        case .machines: "Machines"
        case .credits: "Pay as you go credits"
        }
    }

    var symbol: String {
        switch self {
        case .aiSubscriptions: "gauge.with.dots.needle.33percent"
        case .machines: "desktopcomputer"
        case .credits: "creditcard"
        }
    }

    var summary: String {
        switch self {
        case .aiSubscriptions: "Will Claude, Codex or Gemini last until the reset?"
        case .machines: "CPU, memory and disk of your Macs and Linux boxes."
        case .credits: "What you spend a day, and how long the money lasts."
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
    func chain(thisMac: String) -> [StartingPointBox] {
        let menu = "menubar.rectangle"
        return switch self {
        case .aiSubscriptions:
            [.init(title: "CLIProxy Hub", symbol: "server.rack"), .init(title: "Claude budget", symbol: "square.stack.3d.up"), .init(title: "Your menu bar", symbol: menu)]
        case .machines:
            [.init(title: thisMac, symbol: "desktopcomputer"), .init(title: "Your menu bar", symbol: menu)]
        case .credits:
            [.init(title: "OpenRouter", symbol: "creditcard"), .init(title: "Your menu bar", symbol: menu)]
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
