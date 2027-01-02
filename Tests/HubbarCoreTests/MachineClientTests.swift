import Foundation
import Testing
@testable import HubbarCore

struct MachineClientTests {
    @Test func decodesSnapshotHistoryAndPersistsMachineSamples() throws {
        let client = MachineClient(baseURL: URL(string: "http://mac-studio.local:9410")!, token: "secret-token")
        let req = client.snapshotRequest()
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token")
        #expect(req.url?.path == "/v1/snapshot")

        let histReq = client.historyRequest(hours: 12, maxPoints: 100)
        #expect(histReq.url?.query?.contains("hours=12") == true)
        #expect(histReq.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token")

        let snapshotJSON = Data("""
        {
          "hostname": "mac-studio",
          "os": "macos",
          "arch": "aarch64",
          "observed_at": 1764900000.0,
          "uptime_seconds": 86400,
          "cpu_percent": 42.5,
          "cpu_cores": 24,
          "load_1m": 3.4,
          "load_5m": 2.9,
          "load_15m": 2.2,
          "memory_used_bytes": 34359738368,
          "memory_total_bytes": 68719476736,
          "swap_used_bytes": 0,
          "swap_total_bytes": 0,
          "top_cpu_processes": [
            {"pid": 100, "name": "swiftc", "cpu_percent": 28.0, "memory_bytes": 2147483648, "project": "hubbar", "t3_thread_id": "t3-0f15ee4e"}
          ],
          "top_memory_processes": [],
          "gpus": [{"name": "card0", "percent": 4}, {"name": "card1", "percent": 61.5, "memory_used_bytes": 1073741824, "memory_total_bytes": 8573157376}],
          "t3_threads": [
            {"project": "hubbar", "thread_id": "t3-0f15ee4e", "cpu_percent": 28.0, "memory_bytes": 2147483648, "process_count": 1, "top_process": "swiftc"}
          ]
        }
        """.utf8)

        let snap = try client.decodeSnapshot(snapshotJSON, response: httpResponse(200))
        #expect(snap.hostname == "mac-studio")
        #expect(abs(snap.memoryPercent - 50.0) < 0.01)
        #expect(snap.t3Threads.count == 1)
        #expect(snap.t3Threads[0].project == "hubbar")
        #expect(snap.t3Threads[0].topProcess == "swiftc")
        #expect(snap.gpuPercent == 61.5)
        #expect(snap.gpus.map(\.memoryTotalBytes) == [nil, 8_573_157_376])

        let historyJSON = Data("""
        {
          "hostname": "mac-studio",
          "samples": [
            {"observed_at": 1764899400.0, "cpu_percent": 25.0, "memory_used_bytes": 30000000000, "memory_total_bytes": 68719476736, "load_1m": 2.0},
            {"observed_at": 1764900000.0, "cpu_percent": 42.5, "memory_used_bytes": 34359738368, "memory_total_bytes": 68719476736, "load_1m": 3.4, "gpu_percent": 61.5}
          ]
        }
        """.utf8)
        let samples = try client.decodeHistory(historyJSON, response: httpResponse(200))
        #expect(samples.map(\.gpuPercent) == [nil, 61.5])

        // Persists into HistoryStore v2 machineSample table
        let store = try HistoryStore(file: nil)
        try store.recordMachineSamples(samples, machineID: "mac-studio")
        let loaded = try store.machineSamples(machineID: "mac-studio", since: Date(timeIntervalSince1970: 1_764_899_000))
        #expect(loaded == samples)

        // Handles HTTP errors
        #expect(throws: HubError.unauthorized) {
            _ = try client.decodeSnapshot(Data(), response: httpResponse(401))
        }
        #expect(throws: HubError.http(status: 503)) {
            _ = try client.decodeHistory(Data(), response: httpResponse(503))
        }
    }
}
