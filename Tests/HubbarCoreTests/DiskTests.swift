import AppKit
import Foundation
@testable import HubbarCore
@testable import HubbarUI
import SwiftUI
import Testing

/// Disks from end to end: read from the agent, shown by the Disk block and the machine card, and
/// told when one fills past its bar.
@MainActor
struct DiskTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let gib: UInt64 = 1 << 30

    func machine(_ disks: [DiskUsage]) -> MachineState {
        MachineState(
            id: "build",
            name: "build-01",
            snapshot: MachineSnapshot(hostname: "build-01", observedAt: now, cpuPercent: 18, memoryUsedBytes: 4 * gib, memoryTotalBytes: 16 * gib, disks: disks)
        )
    }

    @Test func theAgentsDisksAreRead() throws {
        let client = MachineClient(baseURL: URL(string: "http://build:9410")!, token: nil)
        let json = Data("""
        {
          "hostname": "build-01", "os": "linux", "arch": "x86_64", "observed_at": 1764900000.0,
          "uptime_seconds": 60, "cpu_percent": 18.0, "cpu_cores": 8, "load_1m": 1, "load_5m": 1, "load_15m": 1,
          "memory_used_bytes": 1, "memory_total_bytes": 2, "swap_used_bytes": 0, "swap_total_bytes": 0,
          "top_cpu_processes": [], "top_memory_processes": [], "t3_threads": [],
          "disks": [
            {"name": "/dev/nvme0n1p2", "mount_point": "/", "total_bytes": 1000, "available_bytes": 390},
            {"name": "/dev/sdb1", "mount_point": "/var/lib/docker", "total_bytes": 1000, "available_bytes": 140}
          ]
        }
        """.utf8)
        let snapshot = try client.decodeSnapshot(json, response: HTTPURLResponse(url: URL(string: "http://build:9410")!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        #expect(snapshot.disks.map(\.mountPoint) == ["/", "/var/lib/docker"])
        #expect(snapshot.fullestDisk?.mountPoint == "/var/lib/docker")
        #expect(snapshot.fullestDisk?.usedPercent == 86)
        #expect(snapshot.disks.map(\.label) == ["/dev/nvme0n1p2", "docker"])

        // Written and read back, as the app caches it.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        #expect(try decoder.decode(MachineSnapshot.self, from: encoder.encode(snapshot)) == snapshot)
    }

    @Test func aDiskKnowsItsRoom() {
        let start = DiskUsage(name: "Macintosh HD", mountPoint: "/", totalBytes: 1000, availableBytes: 250)
        #expect(start.usedBytes == 750 && start.usedPercent == 75 && start.label == "Macintosh HD")
        #expect(DiskUsage(name: "", mountPoint: "/", totalBytes: 0, availableBytes: 0).label == "Start disk")
        #expect(DiskUsage(name: "", mountPoint: "/", totalBytes: 0, availableBytes: 0).usedPercent == 0)
        #expect(DiskUsage(name: "x", mountPoint: "/m", totalBytes: 10, availableBytes: 20).usedBytes == 0)
        #expect(machine([]).snapshot.fullestDisk == nil)
    }

    @Test func aDiskPastItsBarIsTold() {
        let source = SourceConfig(id: "build", kind: .machine, name: "build-01", options: ["alertDisk": "85"])
        func alerts(_ machine: MachineState?, held: Set<String> = []) -> [StudioAlert] {
            AlertWatch.current(budgets: [], outlooks: [:], sources: [source], machines: machine.map { [$0] } ?? [], now: now, held: held)
        }
        let full = machine([DiskUsage(name: "data", mountPoint: "/data", totalBytes: 100 * gib, availableBytes: 10 * gib)])
        let alert = alerts(full).first
        #expect(alert?.id == "machine:build:disk")
        #expect(alert?.title == "build-01 is running out of disk")
        #expect(alert?.detail.hasPrefix("data is 90% full, ") == true)
        #expect(alerts(machine([DiskUsage(name: "data", mountPoint: "/data", totalBytes: 100, availableBytes: 20)])).isEmpty)
        #expect(alerts(machine([])).isEmpty)

        // On, it stays on a little under the bar, and while the machine is not known.
        let held: Set<String> = ["machine:build:disk"]
        #expect(alerts(machine([DiskUsage(name: "d", mountPoint: "/d", totalBytes: 100, availableBytes: 16)]), held: held).count == 1)
        #expect(alerts(nil, held: held).first?.detail == "Still checking its disks.")
        #expect(alerts(nil).isEmpty)
        #expect(alerts(machine([DiskUsage(name: "d", mountPoint: "/d", totalBytes: 100, availableBytes: 20)]), held: held).isEmpty)
        #expect(SourceConfig(id: "m", kind: .machine).alertDisk == nil)
    }

    @Test func theDiskBlockShowsTheFullestDisk() {
        let disks = [
            DiskUsage(name: "Macintosh HD", mountPoint: "/", totalBytes: 1000 * gib, availableBytes: 400 * gib),
            DiskUsage(name: "Archive", mountPoint: "/Volumes/Archive", totalBytes: 4000 * gib, availableBytes: 200 * gib),
        ]
        let reading = MachineDiskBlock.reading(machine(disks))
        #expect(reading?.value == 95.0.percent)
        #expect(reading?.caption == "200 GB free on Archive")
        #expect(reading?.tone == .out)
        #expect(MachineDiskBlock.reading(machine([])) == nil)
        #expect(MachineDiskBlock.tone(50) == .plain && MachineDiskBlock.tone(82) == .tight)

        var content = StudioAndBlocksViewTests().richContent()
        content.machines = [machine(disks), machine([])]
        content.machines[1].id = "empty"
        let block = Block(kind: .machineDisk, subject: .machine("build"), width: .wide)
        #expect(BlockView.shows(block, content))
        #expect(!BlockView.shows(Block(kind: .machineDisk, subject: .machine("empty")), content))
        #expect(MenuBarItem.shows(Block(kind: .machineDisk, subject: .machine("build"), width: .compact), content))
        #expect(BlockInfo.of(.machineDisk).title == "Machine Disk")
        for surface in [Surface.menuBar, .menu, .hover] {
            #expect(surface.studioKinds.contains(.machineDisk))
        }
        for width in Block.Width.allCases {
            let drawn = render(BlockView(block: Block(kind: .machineDisk, subject: .machine("build"), width: width), content: content), size: CGSize(width: 360, height: 200))
            #expect(drawn.width > 0)
        }
        let bar = render(MenuBarItem(block: Block(kind: .machineDisk, subject: .machine("build"), width: .compact), content: content), size: CGSize(width: 120, height: 24))
        #expect(bar.width > 0)
        let list = render(MachinesBlock(block: Block(kind: .machines), content: content), size: CGSize(width: 360, height: 200))
        #expect(list.width > 0)
    }
}
