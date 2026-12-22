import Foundation
import HubbarCore
import SwiftUI

extension MetricInfo {
    static let machine: [MetricInfo] = [
        .name(MachineState.self, "The machine's name."),

        MetricInfo(.cpu, "CPU", "Live CPU use, load average, and recent history.", symbol: "cpu", shapes: [.series, .share], look: .line, bar: .icon, rowTitle: "CPU") { (machine: MachineState, _) in
            let (snapshot, cpu) = (machine.snapshot, machine.snapshot.cpuPercent)
            let tone = Reading.Tone.of(cpu, tight: 65, out: 85)
            return [Reading(
                title: "\(machine.name) CPU", value: cpu.percent, caption: String(format: "load %.2f · %d cores", snapshot.load1m, snapshot.cpuCores), tone: tone,
                help: String(format: "CPU usage on \(machine.name): %d%%, 1m load average %.2f.", Int(cpu.rounded()), snapshot.load1m),
                graph: .share(cpu / 100, color: tone.fill) + machine.graph(\.cpuPercent, tone.fill)
            )]
        },

        MetricInfo(.memory, "Memory", "How much of the machine's memory is in use.", symbol: "memorychip", shapes: [.share, .series], look: .bar, bar: .icon, rowTitle: "RAM") { (machine: MachineState, ask) in
            let (snapshot, percent) = (machine.snapshot, machine.snapshot.memoryPercent)
            let tone = Reading.Tone.of(percent, tight: 75, out: 90)
            // Beside the CPU in a row, memory keeps a color of its own.
            let color = ask.inRow && tone == .plain ? Palette.series(1) : tone.fill
            return [Reading(
                title: "\(machine.name) Memory", value: percent.percent, caption: "\(gigabytes(snapshot.memoryUsedBytes)) / \(gigabytes(snapshot.memoryTotalBytes))", tone: tone,
                help: "Memory used on \(machine.name): \(gigabytes(snapshot.memoryUsedBytes)) of \(gigabytes(snapshot.memoryTotalBytes)).",
                graph: .share(percent / 100, color: color) + machine.graph(\.memoryPercent, color)
            )]
        },

        MetricInfo(.disk, "Disk", "How full the machine's disks are, the fullest first.", symbol: "internaldrive", shapes: [.share, .table], look: .bar, wide: .table, bar: .icon, rowTitle: "Disk") { (machine: MachineState, _) in
            guard let disk = machine.snapshot.fullestDisk else { return [] }
            let free = gigabytes(disk.availableBytes)
            let rows = machine.snapshot.disks.sorted { $0.usedPercent > $1.usedPercent }.prefix(4).map {
                TableRow(name: $0.label, values: ["\(gigabytes($0.availableBytes)) free"], share: $0.usedPercent / 100, color: $0.tone.fill)
            }
            return [Reading(
                title: "\(machine.name) Disk", value: disk.usedPercent.percent, caption: "\(free) free on \(disk.label)", tone: disk.tone,
                help: "\(disk.label) on \(machine.name): \(free) free of \(gigabytes(disk.totalBytes)).",
                graph: .share(disk.usedPercent / 100, color: disk.tone.fill) + (rows.count > 1 ? .table(rows) : Graph())
            )]
        },

        MetricInfo(.network, "Network", "How fast the machine downloads and uploads right now.", symbol: "network", bar: .icon) { (machine: MachineState, _) in
            guard let network = machine.snapshot.network else { return [] }
            let (down, up) = (NetworkRate.format(network.receivedBytesPerSecond), NetworkRate.format(network.sentBytesPerSecond))
            // The menu bar has no caption, so up rides after down there.
            return [Reading(title: "\(machine.name) Network", value: "↓ \(down)", barUnit: " ↑ \(up)", caption: "↑ \(up)", help: "Network on \(machine.name): \(down) down, \(up) up.")]
        },

        MetricInfo(.threads, "T3 threads", "The T3 Code threads at work, with what each takes.", symbol: "terminal", shapes: [.table], look: .table, bar: .icon, place: .badge, showsNumber: false) { (machine: MachineState, _) in
            let threads = machine.snapshot.t3Threads
            guard !threads.isEmpty else { return [] }
            return [Reading(
                title: "T3 Code Threads · \(machine.name)", value: "\(threads.count)", unit: "T3", barUnit: " T3", help: "\(threads.count) T3 Code threads at work on \(machine.name).",
                graph: .table(threads.prefix(4).map { TableRow(symbol: "terminal", name: $0.project, detail: String($0.threadID.prefix(11)), values: [$0.cpuPercent.percent, gigabytes($0.memoryBytes)]) })
            )]
        },

        MetricInfo(.processes, "Processes", "The processes that take the most.", symbol: "list.bullet.rectangle", shapes: [.table], look: .table, bar: .icon, showsNumber: false) { (machine: MachineState, _) in
            guard let top = machine.snapshot.topCPUProcesses.first else { return [] }
            return [Reading(
                title: "Top Processes · \(machine.name)", value: top.name, unit: top.cpuPercent.percent, help: "What takes the most CPU on \(machine.name).",
                graph: .table(machine.snapshot.topCPUProcesses.prefix(5).map { TableRow(name: $0.name, values: [$0.cpuPercent.percent, gigabytes($0.memoryBytes)], isTight: $0.cpuPercent >= 50) })
            )]
        },
    ]

    private static func gigabytes(_ bytes: UInt64) -> String {
        let value = Double(bytes) / 1_073_741_824
        return String(format: value >= 10 ? "%.0f GB" : "%.1f GB", value)
    }
}

private extension MachineState {
    /// A percent over the machine's recent history, once there are two samples to draw between.
    func graph(_ value: KeyPath<MachineSample, Double>, _ color: Color) -> Graph {
        history.count >= 2 ? .series(Series(values: history.map { $0[keyPath: value] }, color: color)) : Graph()
    }
}

extension DiskUsage {
    var tone: Reading.Tone { .of(usedPercent, tight: 80, out: 90) }
}

extension Reading.Tone {
    static func of(_ value: Double, tight: Double, out: Double) -> Reading.Tone {
        value >= out ? .out : value >= tight ? .tight : .plain
    }
}
