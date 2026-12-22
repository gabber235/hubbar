import Foundation

/// The time, and waiting for it to pass. Tests move it by hand.
public struct AppClock: Sendable {
    public var now: @Sendable () -> Date
    /// Waits this many seconds; throws when the task is cancelled meanwhile.
    public var sleep: @Sendable (TimeInterval) async throws -> Void

    public init(now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (TimeInterval) async throws -> Void) {
        self.now = now
        self.sleep = sleep
    }

    public static let system = AppClock(now: { Date() }, sleep: { try await Task.sleep(for: .seconds($0)) })
}

/// Reads one source over and over at its own pace, whatever its kind, and tells how each read
/// went. Once stopped it tells nothing more, also not the answer of a read that was under way.
@MainActor
final class SourcePoller {
    enum Outcome {
        case answered(SourceSnapshot)
        /// What went wrong, in plain words.
        case failed(String)
    }

    let source: SourceConfig
    private let adapter: any SourceAdapter
    private let interval: TimeInterval
    private let clock: AppClock
    private let recorder: HistoryRecorder?
    private let tell: (Outcome) -> Void
    private var loop: Task<Void, Never>?

    init(source: SourceConfig, adapter: any SourceAdapter, clock: AppClock, recorder: HistoryRecorder?, tell: @escaping (Outcome) -> Void) {
        self.source = source
        self.adapter = adapter
        interval = type(of: adapter).declaration.interval(for: source)
        self.clock = clock
        self.recorder = recorder
        self.tell = tell
    }

    /// Reads now and then at the source's pace. Reading again while a read is under way drops
    /// that one, so its answer can never land over the newer.
    func readNow() {
        loop?.cancel()
        loop = Task { [weak self, clock, interval] in
            while !Task.isCancelled {
                await self?.poll()
                do { try await clock.sleep(interval) } catch { return }
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func poll() async {
        let outcome: Outcome
        do {
            var snapshot = try await adapter.read(now: clock.now())
            guard !Task.isCancelled else { return }
            if let recorder { snapshot = await recorder.record(snapshot) }
            outcome = .answered(snapshot)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            outcome = .failed(SourceProblem.describe(error, source: source))
        }
        guard !Task.isCancelled else { return }
        tell(outcome)
    }
}
