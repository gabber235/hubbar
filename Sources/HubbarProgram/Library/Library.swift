import Foundation

/// What comes with hubbar, written in its own language like anyone's programs.
public enum Library {
    /// The libraries a program can `use`.
    public static let standard = [
        "std": String(decoding: PackageResources.std_hub, as: UTF8.self),
        "blocks": String(decoding: PackageResources.blocks_hub, as: UTF8.self),
        "forecast": String(decoding: PackageResources.forecast_hub, as: UTF8.self),
    ]
    /// Whole programs to read and start from.
    public static let examples = [
        "budgets": String(decoding: PackageResources.budgets_hub, as: UTF8.self),
        "machines": String(decoding: PackageResources.machines_hub, as: UTF8.self),
        "runs": String(decoding: PackageResources.runs_hub, as: UTF8.self),
        "usage": String(decoding: PackageResources.usage_hub, as: UTF8.self),
        "development": String(decoding: PackageResources.development_hub, as: UTF8.self),
        "codex": String(decoding: PackageResources.codex_hub, as: UTF8.self),
    ]

    /// A function of a library, with what the lines above it say.
    public struct Function: Sendable {
        public let library: String
        public let usage: String
        public let meaning: String
    }

    public static let functions: [Function] = ["std", "blocks", "forecast"].flatMap { library in
        var above: [Substring] = []
        return (standard[library] ?? "").split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> Function? in
            if line.hasPrefix("// ") {
                above.append(line.dropFirst(3))
                return nil
            }
            defer { above = [] }
            guard line.hasPrefix("func "), let end = line.firstIndex(of: "{") else { return nil }
            return Function(library: library, usage: line[..<end].dropFirst(5).trimmingCharacters(in: .whitespaces), meaning: above.joined(separator: " "))
        }
    }
}
