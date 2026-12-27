/// Something wrong with a program or a recording, with where it is.
public struct ProgramError: Error, CustomStringConvertible, Equatable {
    /// Such as `machines.hub:12:5`; empty when it is not about one place.
    public let place: String
    public let problem: String
    /// The word that was used wrongly, when it was one.
    let word: String?

    public init(_ problem: String, at place: String = "") {
        self.init(problem, at: place, word: nil)
    }

    init(_ problem: String, at place: String = "", word: String?) {
        self.place = place
        self.problem = problem
        self.word = word
    }

    init(_ problem: String, at place: Place) { self.init(problem, at: place.description, word: nil) }

    func at(_ place: Place) -> ProgramError { at(place.description) }
    func at(_ place: String) -> ProgramError { self.place.isEmpty ? ProgramError(problem, at: place, word: word) : self }

    public var description: String {
        (place.isEmpty ? problem : "\(place): \(problem)") + (word.flatMap { Word.named[$0] }.map { ". Use: \($0.usage)" } ?? "")
    }
}
