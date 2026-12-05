import Foundation

/// Output of one local CLI invocation, injectable for deterministic unit tests.
public struct CommandOutput: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: Data
    public var stderr: Data

    public init(exitCode: Int32, stdout: Data, stderr: Data = Data()) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Reads quota windows from the local Antigravity CLI (`agy usage --json`).
///
/// Antigravity does not allow proxying through CLIProxyAPI, and its usage is shared across all
/// machines signed into the same account. Each model group in `agy usage --json` (such as
/// "Gemini Models" and "Claude and GPT models") becomes a Hubbar `Account`, with high-precision
/// floating-point `usedPercent` values that Hubbar's self-bookkeeper turns into hourly usage history.
public struct AntigravityCLI: Sendable {
    public typealias CommandRunner = @Sendable (_ executable: String, _ arguments: [String], _ timeout: Duration) async throws -> CommandOutput

    public let sourceID: String
    public let executablePath: String?
    public let timeout: Duration
    private let run: CommandRunner

    public init(
        sourceID: String = "antigravity",
        executablePath: String? = nil,
        timeout: Duration = .seconds(20),
        run: @escaping CommandRunner = AntigravityCLI.runProcess
    ) {
        self.sourceID = sourceID
        self.executablePath = executablePath
        self.timeout = timeout
        self.run = run
    }

    /// Standard install locations searched when no custom path is configured.
    public static func defaultSearchPaths(home: URL = FileManager.default.homeDirectoryForCurrentUser, user: String = NSUserName()) -> [String] {
        [
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/etc/profiles/per-user/\(user)/bin/agy",
            home.appending(path: ".local/bin/agy").path,
            home.appending(path: "bin/agy").path,
        ]
    }

    /// Resolves the `agy` executable path if present on this machine.
    public static func discoverExecutable(
        configuredPath: String? = nil,
        searchPaths: [String]? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        if let configured = configuredPath?.trimmingCharacters(in: .whitespacesAndNewlines), !configured.isEmpty {
            return isExecutable(configured) ? configured : nil
        }
        let candidates = searchPaths ?? defaultSearchPaths()
        if let found = candidates.first(where: isExecutable) { return found }
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":") {
                let candidate = "\(dir)/agy"
                if isExecutable(candidate) { return candidate }
            }
        }
        return nil
    }

    /// Invokes `agy usage --json` and decodes its model groups into a `SourceSnapshot`.
    public func poll(now: Date = Date(), previousQuotas: [AccountID: [QuotaWindow]] = [:]) async throws -> SourceSnapshot {
        let executable: String
        if let configured = executablePath?.trimmingCharacters(in: .whitespacesAndNewlines), !configured.isEmpty {
            executable = configured
        } else if let discovered = Self.discoverExecutable() {
            executable = discovered
        } else {
            throw SourceError.cliNotFound("Antigravity (agy)")
        }

        let output = try await run(executable, ["usage", "--json"], timeout)
        guard output.exitCode == 0 else {
            let err = String(data: output.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw SourceError.cliFailed(exitCode: output.exitCode, stderr: err)
        }
        return try decode(output.stdout, observedAt: now, previousQuotas: previousQuotas)
    }

    /// Parses raw `agy usage --json` bytes into a `SourceSnapshot`.
    public func decode(_ data: Data, observedAt: Date, previousQuotas: [AccountID: [QuotaWindow]] = [:]) throws -> SourceSnapshot {
        let wire: WireResponse
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            wire = try decoder.decode(WireResponse.self, from: data)
        } catch {
            throw SourceError.malformed(error.localizedDescription)
        }

        if let status = wire.status, status.uppercased() != "SUCCESS" {
            throw SourceError.malformed("CLI reported status \(status)")
        }
        guard let groups = wire.command?.data?.groups else {
            throw SourceError.malformed("Missing command.data.groups in agy usage output")
        }

        var accounts: [Account] = []
        var quotas: [AccountID: [QuotaWindow]] = [:]
        var plans: [AccountID: String] = [:]
        var active: Set<AccountID> = []

        for group in groups {
            let slug = Self.slug(group.name)
            let id = AccountID(rawValue: "\(sourceID):\(slug)")
            let windows = group.buckets
                .map { bucket -> QuotaWindow in
                    let used = max(0, min(100, (1.0 - bucket.remainingFraction) * 100.0))
                    // Antigravity reports Unix epoch 0 when a window has not started yet.
                    let reset = bucket.resetTime.flatMap { $0.timeIntervalSince1970 > 1 ? $0 : nil }
                    return QuotaWindow(length: Self.windowLength(bucket.window), usedPercent: used, resetsAt: reset)
                }
                .sorted { $0.length.seconds < $1.length.seconds }

            let exhausted = windows.filter { $0.usedPercent >= 99.999 }
            let status: AccountStatus = exhausted.isEmpty
                ? .active
                : .unavailable(until: exhausted.compactMap(\.resetsAt).min())

            let account = Account(
                id: id,
                provider: .antigravity,
                label: group.name,
                status: status,
                requestsServed: 0,
                recentRequests: [],
                sourceID: sourceID
            )
            accounts.append(account)
            quotas[id] = windows
            plans[id] = "Antigravity"

            if Self.hasIncreased(current: windows, previous: previousQuotas[id] ?? []) {
                active.insert(id)
            }
        }

        return SourceSnapshot(
            sourceID: sourceID,
            observedAt: observedAt,
            accounts: accounts,
            quotas: quotas,
            plans: plans,
            activeAccounts: active
        )
    }

    static func windowLength(_ raw: String) -> WindowLength {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "5h", "5hr", "5hours", "five_hour", "fivehour":
            return .fiveHours
        case "weekly", "7d", "week", "seven_day", "sevenday":
            return .weekly
        default:
            if lower.hasSuffix("h"), let hours = Int(lower.dropLast()), hours > 0 {
                return .seconds(hours * 3600)
            }
            if lower.hasSuffix("d"), let days = Int(lower.dropLast()), days > 0 {
                return .seconds(days * 86_400)
            }
            if lower.hasSuffix("m"), let minutes = Int(lower.dropLast()), minutes > 0 {
                return .seconds(minutes * 60)
            }
            return .weekly
        }
    }

    static func slug(_ name: String) -> String {
        let parts = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        return parts.isEmpty ? "group" : parts.joined(separator: "-")
    }

    /// True if any window's usage rose since the prior reading (ignoring resets where usage drops).
    static func hasIncreased(current: [QuotaWindow], previous: [QuotaWindow]) -> Bool {
        guard !previous.isEmpty else { return false }
        for window in current {
            if let old = previous.first(where: { $0.length == window.length }),
               window.usedPercent - old.usedPercent > 1e-5 {
                return true
            }
        }
        return false
    }

    /// Runs an executable off the cooperative thread pool with concurrent pipe draining,
    /// structured cancellation, and a timeout.
    public static func runProcess(executable: String, arguments: [String], timeout: Duration) async throws -> CommandOutput {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let gate = ResumeGate()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let ioQueue = DispatchQueue(label: "hubbar.antigravity.io", qos: .utility, attributes: .concurrent)
                let readGroup = DispatchGroup()
                let buffers = PipeBuffers()

                if Task.isCancelled || gate.isCancelled {
                    if gate.claim() {
                        continuation.resume(throwing: CancellationError())
                    }
                    return
                }

                do {
                    try process.run()
                } catch {
                    let ns = error as NSError
                    let isMissing = (ns.domain == NSCocoaErrorDomain && ns.code == NSFileNoSuchFileError)
                        || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOENT))
                    if gate.claim() {
                        if isMissing {
                            continuation.resume(throwing: SourceError.cliNotFound(executable))
                        } else {
                            continuation.resume(throwing: SourceError.cliFailed(exitCode: -1, stderr: error.localizedDescription))
                        }
                    }
                    return
                }

                // Drain stdout and stderr concurrently so large outputs never deadlock on the OS pipe buffer.
                readGroup.enter()
                ioQueue.async {
                    buffers.setStdout(outPipe.fileHandleForReading.readDataToEndOfFile())
                    readGroup.leave()
                }
                readGroup.enter()
                ioQueue.async {
                    buffers.setStderr(errPipe.fileHandleForReading.readDataToEndOfFile())
                    readGroup.leave()
                }

                // Start the timeout timer only after launch succeeded so it is never cancelled while suspended.
                let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                let timeoutNs = timeout.components.seconds * 1_000_000_000 + timeout.components.attoseconds / 1_000_000_000
                timer.schedule(deadline: .now() + .nanoseconds(Int(max(1, timeoutNs))))
                timer.setEventHandler {
                    if gate.claim() {
                        if process.isRunning { process.terminate() }
                        continuation.resume(throwing: SourceError.timeout(URL(filePath: executable).lastPathComponent))
                    }
                }
                timer.resume()

                if Task.isCancelled || gate.isCancelled {
                    timer.cancel()
                    if process.isRunning { process.terminate() }
                    if gate.claim() {
                        continuation.resume(throwing: CancellationError())
                    }
                    return
                }

                process.terminationHandler = { proc in
                    timer.cancel()
                    readGroup.notify(queue: ioQueue) {
                        if gate.claim() {
                            if gate.isCancelled {
                                continuation.resume(throwing: CancellationError())
                            } else {
                                let (stdout, stderr) = buffers.snapshot()
                                continuation.resume(returning: CommandOutput(
                                    exitCode: proc.terminationStatus,
                                    stdout: stdout,
                                    stderr: stderr
                                ))
                            }
                        }
                    }
                }
            }
        } onCancel: {
            gate.markCancelled()
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private struct WireResponse: Decodable {
        let status: String?
        let command: WireCommand?
    }

    private struct WireCommand: Decodable {
        let name: String?
        let data: WireData?
    }

    private struct WireData: Decodable {
        let description: String?
        let groups: [WireGroup]?
    }

    private struct WireGroup: Decodable {
        let name: String
        let description: String?
        let buckets: [WireBucket]
    }

    private struct WireBucket: Decodable {
        let id: String?
        let name: String?
        let window: String
        let remainingFraction: Double
        let resetTime: Date?

        enum CodingKeys: String, CodingKey {
            case id, name, window
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }
}

private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var cancelled = false

    func markCancelled() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return false }
        done = true
        return true
    }
}

private final class PipeBuffers: @unchecked Sendable {
    private let lock = NSLock()
    private var stdout = Data()
    private var stderr = Data()

    func setStdout(_ data: Data) {
        lock.lock()
        stdout = data
        lock.unlock()
    }

    func setStderr(_ data: Data) {
        lock.lock()
        stderr = data
        lock.unlock()
    }

    func snapshot() -> (Data, Data) {
        lock.lock()
        defer { lock.unlock() }
        return (stdout, stderr)
    }
}
