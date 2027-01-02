import Foundation

/// A machine that runs `hubbar-node`: how busy it is now, and lately.
public actor MachineSource: SourceAdapter {
    public static let declaration = SourceDeclaration(
        kind: .machine,
        defaultName: { _ in "Machine" },
        title: { _ in "Machine agents" },
        server: "hubbar-node",
        settings: [
            .init(key: "url", label: "Agent URL", input: .url, required: true),
            .init(key: "pollSeconds", label: "Poll interval seconds", input: .seconds),
            .init(key: "alertCPU", label: "CPU above (%)", input: .percent),
            .init(key: "alertMemory", label: "Memory above (%)", input: .percent),
            .init(key: "alertDisk", label: "Disk above (%)", input: .percent),
        ],
        secrets: [.init(key: "token", words: "token")],
        pace: .init(standard: 10, fastest: 3)
    )

    /// A longer gap than this since the last read is filled in from the machine's own history.
    private static let gap: TimeInterval = 60

    private let source: SourceConfig
    private let client: MachineClient?
    private var lastRead: Date?
    private var runs = MachineRuns()
    private var requests = MachineRequests()

    public init(source: SourceConfig, secrets: [String: String], access: SourceAccess) {
        self.source = source
        client = source.url.map { MachineClient(baseURL: $0, token: secrets["token"], transport: access.transport) }
    }

    public func read(now: Date) async throws -> SourceSnapshot {
        guard let client else {
            throw SourceError.notSetUp("hubbar-node's address is missing or not one hubbar can use. Check it under Connections.")
        }
        let reading = try await client.snapshot()
        var samples: [MachineSample] = []
        if lastRead.map({ now.timeIntervalSince($0) > Self.gap }) ?? true {
            samples = (try? await client.history(hours: 6, maxPoints: 120)) ?? []
        }
        var runs = runs, requests = requests
        await runs.read(from: client, now: now)
        await requests.read(from: client, now: now)
        try Task.checkCancellation()
        self.runs = runs
        self.requests = requests
        lastRead = now
        if samples.isEmpty { samples = [MachineSample(reading)] }
        return SourceSnapshot(
            sourceID: source.id,
            observedAt: now,
            machine: MachineState(id: source.id, name: source.name, snapshot: reading, history: samples, runs: runs.known(at: now), waiting: runs.waiting(at: now), requests: requests.known)
        )
    }

    public static func connectedWords(_ snapshot: SourceSnapshot) -> String {
        guard let reading = snapshot.machine?.snapshot else { return "Connected." }
        return "Connected to \(reading.hostname): \(reading.cpuCores.counted("core")), \(reading.disks.count.counted("disk"))."
    }
}

private extension MachineSample {
    init(_ reading: MachineSnapshot) {
        self.init(
            observedAt: reading.observedAt,
            cpuPercent: reading.cpuPercent,
            memoryUsedBytes: reading.memoryUsedBytes,
            memoryTotalBytes: reading.memoryTotalBytes,
            load1m: reading.load1m,
            gpuPercent: reading.gpuPercent
        )
    }
}
