import Foundation

/// A CLIProxyAPI hub: its accounts, and each account's quota, which the hub asks the provider for.
public actor HubSource: SourceAdapter {
    public static let declaration = SourceDeclaration(
        kind: .cliProxy,
        defaultName: { _ in "CLIProxy Hub" },
        title: { _ in "CLI Proxy" },
        server: "the hub",
        settings: [
            .init(key: "url", label: "Hub URL", input: .url, required: true),
            .init(key: "usageKeeperURL", label: "Usage Keeper URL", input: .url),
        ],
        secrets: [
            .init(key: "management-key", words: "management key", required: true),
            .init(key: "usage-keeper-password", words: "Usage Keeper password", sentTo: "usageKeeperURL"),
        ],
        pace: .init(standard: 15)
    )

    /// Accounts are listed on every read, but providers are asked for a quota this often: more for
    /// the account in use.
    private static let quotaInterval: TimeInterval = 300
    private static let busyQuotaInterval: TimeInterval = 60

    public nonisolated let requestLog: UsageKeeperClient?
    private let source: SourceConfig
    private let client: Result<HubClient, SourceError>
    private let history: HistoryStore?
    private var activity = Activity()
    private var askedAt: [AccountID: Date] = [:]
    private var quotas: [AccountID: [QuotaWindow]] = [:]
    private var plans: [AccountID: String] = [:]
    private var savedResets: [AccountID: SavedResets] = [:]
    private var spareCredits: [AccountID: SpareCredits] = [:]

    public init(source: SourceConfig, secrets: [String: String], access: SourceAccess) {
        self.source = source
        history = access.history
        if let url = source.url {
            if let key = secrets["management-key"], !key.isEmpty {
                client = .success(HubClient(api: HubAPI(baseURL: url, managementKey: key), transport: access.transport))
            } else {
                client = .failure(.notSetUp("No management key yet. Paste it under Connections."))
            }
        } else {
            client = .failure(.notSetUp("The hub's address is missing or not one hubbar can use. Check it under Connections."))
        }
        if let url = source.usageKeeperURL, let password = secrets["usage-keeper-password"], !password.isEmpty {
            requestLog = UsageKeeperClient(api: UsageKeeperAPI(baseURL: url), password: password, transport: access.transport)
        } else {
            requestLog = nil
        }
    }

    public func read(now: Date) async throws -> SourceSnapshot {
        let client = try client.get()
        activity.observe(try await client.snapshot())
        let fresh = await readQuotas(client, now: now)
        try Task.checkCancellation()
        return SourceSnapshot(
            sourceID: source.id,
            observedAt: now,
            accounts: activity.ordered.map { account in
                Account(
                    id: source.accountID(account.id),
                    provider: account.provider,
                    label: account.label,
                    status: account.status,
                    requestsServed: account.requestsServed,
                    recentRequests: account.recentRequests,
                    sourceID: source.id
                )
            },
            quotas: quotas,
            plans: plans,
            savedResets: savedResets,
            spareCredits: spareCredits,
            activeAccounts: Set(activity.lastGrown.map(source.accountID)),
            freshQuotas: fresh
        )
    }

    public static func connectedWords(_ snapshot: SourceSnapshot) -> String {
        "Connected. \(snapshot.accounts.count.counted("account"))."
    }

    /// Asks for the quotas that are due, side by side, and returns the accounts that gave one. An
    /// account that gives none keeps its last quota, or the one the history knows, and is asked
    /// again when it is next due.
    private func readQuotas(_ client: HubClient, now: Date) async -> Set<AccountID> {
        let due = activity.ordered.filter { account in
            let interval = account.id == activity.busy ? Self.busyQuotaInterval : Self.quotaInterval
            return askedAt[account.id].map { now.timeIntervalSince($0) >= interval } ?? true
        }
        for account in due { askedAt[account.id] = now }

        let answers = await withTaskGroup(of: (AccountID, plan: String?, usage: AccountUsage?).self) { group in
            for account in due {
                let needsPlan = plans[source.accountID(account.id)] == nil
                group.addTask {
                    let plan = needsPlan ? try? await client.plan(for: account) : nil
                    return (account.id, plan, try? await client.usage(for: account, now: now))
                }
            }
            var answers: [(AccountID, plan: String?, usage: AccountUsage?)] = []
            for await answer in group { answers.append(answer) }
            return answers
        }

        var fresh: Set<AccountID> = []
        for (raw, plan, usage) in answers {
            let id = source.accountID(raw)
            if let plan = usage?.plan ?? plan { plans[id] = plan }
            if let usage {
                quotas[id] = usage.windows
                savedResets[id] = usage.savedResets
                spareCredits[id] = usage.credits
                fresh.insert(id)
            } else if quotas[id] == nil, let stored = try? history?.lastKnownWindows(account: id, now: now), !stored.isEmpty {
                quotas[id] = stored
            }
        }
        return fresh
    }
}
