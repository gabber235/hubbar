import Foundation

/// The budgets, and what they can be made of, as the window and `hubbarctl` show them.
public struct BudgetsShown: Codable, Equatable, Sendable {
    /// Something a step can use.
    public struct Choice: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// In the order they are listed and used.
    public var budgets: [Config.Budget]
    public var accounts: [Choice]
    public var credits: [Choice]

    public init(budgets: [Config.Budget] = [], accounts: [Choice] = [], credits: [Choice] = []) {
        self.budgets = budgets
        self.accounts = accounts
        self.credits = credits
    }

    /// The accounts no budget uses. Each stands on its own.
    public var alone: [Choice] { accounts.filter { budgets.owner(ofAccount: $0.id) == nil } }
}
