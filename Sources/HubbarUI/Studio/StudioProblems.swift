import HubbarCore
import SwiftUI

/// A turned on source that can't be read right now.
struct SourceTrouble: Equatable, Identifiable {
    let id: String
    let name: String
    let message: String
}

extension MenuContent {
    /// The turned on sources whose last read failed, in the order they are set up.
    var troubles: [SourceTrouble] {
        sources.compactMap { source in
            guard source.enabled, let message = sourceHealth[source.id]?.errorMessage else { return nil }
            return SourceTrouble(id: source.id, name: source.displayName, message: message)
        }
    }

    /// How old a source's numbers are, as "Numbers from 5 min ago", when it last read well.
    func staleWords(for sourceID: String) -> String? {
        lastSeen[sourceID].map { "Numbers from \(ageWords(since: $0, now: now))" }
    }
}

/// The live bar's word on which sources can't be read: the first, and how many more. Clicking it
/// goes to that source.
struct StudioProblemLine: View {
    let troubles: [SourceTrouble]
    let open: (SourceTrouble) -> Void

    var body: some View {
        if let first = troubles.first {
            Button {
                open(first)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption)
                    Text(Self.words(troubles)).lineLimit(1)
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(Palette.out)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Palette.out.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(first.message)
            .accessibilityIdentifier("live-problem")
        }
    }

    static func words(_ troubles: [SourceTrouble]) -> String {
        guard let first = troubles.first else { return "" }
        let more = troubles.count - 1
        return more == 0 ? "Can't read \(first.name)" : "Can't read \(first.name), and \(more) more"
    }
}
