import Foundation
import Testing
@testable import HubbarCore

struct HistoryRecorderTests {
    let store = try! HistoryStore(file: nil)
    let start = date("2026-11-28T08:00:00Z")

    private func sample(_ seconds: Double) -> MachineSample {
        MachineSample(observedAt: start + seconds, cpuPercent: seconds.truncatingRemainder(dividingBy: 90), memoryUsedBytes: 1, memoryTotalBytes: 2, load1m: 1)
    }

    /// What the machine shows once it told these samples, `seconds` after the start.
    private func shown(by recorder: HistoryRecorder, at seconds: Double, telling samples: [MachineSample]) async -> [MachineSample]? {
        let snapshot = MachineSnapshot(hostname: "forge", observedAt: start + seconds, cpuPercent: 1, memoryUsedBytes: 1, memoryTotalBytes: 2)
        let answer = await recorder.record(SourceSnapshot(sourceID: "forge", observedAt: start + seconds, machine: MachineState(id: "forge", name: "forge", snapshot: snapshot, history: samples)))
        #expect(answer.historyProblem == nil)
        return answer.machine?.history
    }

    private func stored() throws -> [MachineSample] { try store.machineSamples(machineID: "forge", since: .distantPast) }

    @Test func `a machine shows every sample at once, and they are stored together each minute`() async throws {
        let recorder = HistoryRecorder(store: store), all = (0 ... 6).map { sample(Double($0) * 10) }
        for (index, one) in all.enumerated() {
            #expect(await shown(by: recorder, at: Double(index) * 10, telling: [one]) == Array(all[...index]))
            #expect(try stored().count == (index < 6 ? 1 : 7))
        }
        #expect(try stored() == all)
    }

    @Test func `after a restart it shows what was stored, and what the machine fills in only once`() async throws {
        _ = await shown(by: HistoryRecorder(store: store), at: 20, telling: [sample(0), sample(20)])
        let again = HistoryRecorder(store: store)
        #expect(await shown(by: again, at: 60, telling: [sample(20), sample(10), sample(60)]) == [0, 10, 20, 60].map(sample))
        #expect(try stored() == [0, 10, 20, 60].map(sample))
    }

    @Test func `it shows six hours`() async throws {
        let recorder = HistoryRecorder(store: store), hour = 3600.0
        _ = await shown(by: recorder, at: hour, telling: [sample(0), sample(hour)])
        #expect(await shown(by: recorder, at: 6.5 * hour, telling: [sample(6.5 * hour)]) == [hour, 6.5 * hour].map(sample))
    }
}
