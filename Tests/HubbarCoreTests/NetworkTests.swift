import AppKit
import Foundation
@testable import HubbarCore
@testable import HubbarUI
import SwiftUI
import Testing

/// Network speed from end to end: read from the agent, also from one older than network, and
/// shown by the Network block and in the menu bar.
@MainActor
struct NetworkTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let gib: UInt64 = 1 << 30

    func machine(_ network: NetworkRate?) -> MachineState {
        MachineState(
            id: "build",
            name: "build-01",
            snapshot: MachineSnapshot(hostname: "build-01", observedAt: now, cpuPercent: 18, memoryUsedBytes: 4 * gib, memoryTotalBytes: 16 * gib, network: network)
        )
    }

    func decode(_ extra: String) throws -> MachineSnapshot {
        let client = MachineClient(baseURL: URL(string: "http://build:9410")!, token: nil)
        let json = Data("""
        {
          "hostname": "build-01", "os": "linux", "arch": "x86_64", "observed_at": 1764900000.0,
          "uptime_seconds": 60, "cpu_percent": 18.0, "cpu_cores": 8, "load_1m": 1, "load_5m": 1, "load_15m": 1,
          "memory_used_bytes": 1, "memory_total_bytes": 2, "swap_used_bytes": 0, "swap_total_bytes": 0,
          "top_cpu_processes": [], "top_memory_processes": [], "t3_threads": []\(extra)
        }
        """.utf8)
        return try client.decodeSnapshot(json, response: HTTPURLResponse(url: URL(string: "http://build:9410")!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    @Test func theAgentsNetworkIsRead() throws {
        let snapshot = try decode(#", "network": {"received_bytes_per_second": 1250000.5, "sent_bytes_per_second": 80000}"#)
        #expect(snapshot.network == NetworkRate(receivedBytesPerSecond: 1_250_000.5, sentBytesPerSecond: 80000))

        // Written and read back, as the app caches it.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        #expect(try decoder.decode(MachineSnapshot.self, from: encoder.encode(snapshot)) == snapshot)
    }

    @Test func anAgentWithoutNetworkStillReads() throws {
        #expect(try decode("").network == nil)
        // An agent that has only one reading yet sends null.
        #expect(try decode(#", "network": null"#).network == nil)
    }

    @Test func aRateReadsInPlainUnits() {
        #expect(NetworkRate.format(0) == "0 B/s")
        #expect(NetworkRate.format(-5) == "0 B/s")
        #expect(NetworkRate.format(512) == "512 B/s")
        #expect(NetworkRate.format(999.6) == "1.0 KB/s")
        #expect(NetworkRate.format(1_500) == "1.5 KB/s")
        #expect(NetworkRate.format(840_000) == "840 KB/s")
        #expect(NetworkRate.format(12_400_000) == "12 MB/s")
        #expect(NetworkRate.format(9_940_000) == "9.9 MB/s")
        #expect(NetworkRate.format(2_500_000_000) == "2.5 GB/s")
        #expect(NetworkRate.format(5_000_000_000_000) == "5000 GB/s")
    }

    @Test func theNetworkBlockShowsDownAndUp() {
        let rate = NetworkRate(receivedBytesPerSecond: 3_200_000, sentBytesPerSecond: 410_000)
        let reading = MachineNetworkBlock.reading(machine(rate))
        #expect(reading?.title == "build-01 Network")
        #expect(reading?.value == "↓ 3.2 MB/s")
        #expect(reading?.caption == "↑ 410 KB/s")
        #expect(reading?.barUnit == " ↑ 410 KB/s")
        #expect(reading?.help == "Network on build-01: 3.2 MB/s down, 410 KB/s up.")
        #expect(MachineNetworkBlock.reading(machine(nil)) == nil)

        var content = StudioAndBlocksViewTests().richContent()
        content.machines = [machine(rate), machine(nil)]
        content.machines[1].id = "old"
        let block = Block(kind: .machineNetwork, subject: .machine("build"), width: .wide)
        #expect(BlockView.shows(block, content))
        #expect(!BlockView.shows(Block(kind: .machineNetwork, subject: .machine("old")), content))
        #expect(MenuBarItem.shows(Block(kind: .machineNetwork, subject: .machine("build"), width: .compact), content))
        #expect(!MenuBarItem.shows(Block(kind: .machineNetwork, subject: .machine("old"), width: .compact), content))
        #expect(BlockInfo.of(.machineNetwork).title == "Machine Network")
        for surface in [Surface.menuBar, .menu, .hover] {
            #expect(surface.studioKinds.contains(.machineNetwork))
        }
        for width in Block.Width.allCases {
            let drawn = render(BlockView(block: Block(kind: .machineNetwork, subject: .machine("build"), width: width), content: content), size: CGSize(width: 360, height: 200))
            #expect(drawn.width > 0)
        }
        let bar = render(MenuBarItem(block: Block(kind: .machineNetwork, subject: .machine("build"), width: .compact), content: content), size: CGSize(width: 160, height: 24))
        #expect(bar.width > 0)
    }
}
