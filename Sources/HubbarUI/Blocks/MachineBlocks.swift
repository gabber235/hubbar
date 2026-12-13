import HubbarCore
import SwiftUI

/// Lists every monitored physical/remote machine with live CPU & memory meters and active T3 threads.
struct MachinesBlock: View {
    let block: Block
    let content: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ListTitle(text: "Machines")
            ForEach(content.machines) { machine in
                MachineRow(machine: machine)
                    .modifier(HoverHighlight())
                    .hoverPopUp(for: .machine(machine.id), content: content, panelID: block.options["hoverPanel"])
            }
        }
    }
}

private struct MachineRow: View {
    let machine: MachineState

    var body: some View {
        let snap = machine.snapshot
        let cpuTone = snap.cpuPercent >= 85 ? Palette.out : snap.cpuPercent >= 65 ? Palette.tight : Palette.used
        let memTone = snap.memoryPercent >= 90 ? Palette.out : snap.memoryPercent >= 75 ? Palette.tight : Palette.series(1)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(cpuTone).frame(width: 6, height: 6)
                Text(machine.name).font(.callout.weight(.medium)).lineLimit(1)
                if !snap.t3Threads.isEmpty {
                    Text("\(snap.t3Threads.count) T3")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 6)
                Text(verbatim: "CPU \(snap.cpuPercent.percent)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(snap.cpuPercent >= 65 ? cpuTone : .secondary)
                Text(verbatim: "RAM \(snap.memoryPercent.percent)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(snap.memoryPercent >= 75 ? memTone : .secondary)
                if let disk = snap.fullestDisk {
                    Text(verbatim: "Disk \(disk.usedPercent.percent)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(disk.usedPercent >= 80 ? MachineDiskBlock.tone(disk.usedPercent).text : .secondary)
                }
            }
            HStack(spacing: 8) {
                Meter(value: snap.cpuPercent / 100, color: cpuTone, height: 4)
                Meter(value: snap.memoryPercent / 100, color: memTone, height: 4)
            }
        }
    }
}

/// CPU reading + sparkline for one machine.
@MainActor
enum MachineCPUBlock {
    static func reading(_ machine: MachineState) -> Reading {
        let cpu = machine.snapshot.cpuPercent
        let tone: Reading.Tone = cpu >= 85 ? .out : cpu >= 65 ? .tight : .plain
        return Reading(
            title: "\(machine.name) CPU",
            value: cpu.percent,
            unit: nil,
            barUnit: nil,
            caption: String(format: "load %.2f · %d cores", machine.snapshot.load1m, machine.snapshot.cpuCores),
            tone: tone,
            help: "CPU usage on \(machine.name): \(cpu.percent), 1m load average \(String(format: "%.2f", machine.snapshot.load1m))."
        )
    }

    struct View: SwiftUI.View {
        let machine: MachineState
        let width: Block.Width

        var body: some SwiftUI.View {
            let reading = MachineCPUBlock.reading(machine)
            StatView(reading: reading, width: width) {
                if machine.history.count >= 2 {
                    Sparkline(values: machine.history.map(\.cpuPercent), color: reading.tone.fill)
                        .frame(height: width == .wide ? 38 : 26)
                } else {
                    Meter(value: machine.snapshot.cpuPercent / 100, color: reading.tone.fill, height: 6)
                }
            }
        }
    }
}

/// Memory usage reading + bar for one machine.
@MainActor
enum MachineMemoryBlock {
    static func reading(_ machine: MachineState) -> Reading {
        let snap = machine.snapshot
        let pct = snap.memoryPercent
        let tone: Reading.Tone = pct >= 90 ? .out : pct >= 75 ? .tight : .plain
        return Reading(
            title: "\(machine.name) Memory",
            value: pct.percent,
            unit: nil,
            barUnit: nil,
            caption: "\(formatGiB(snap.memoryUsedBytes)) / \(formatGiB(snap.memoryTotalBytes))",
            tone: tone,
            help: "Memory used on \(machine.name): \(formatGiB(snap.memoryUsedBytes)) of \(formatGiB(snap.memoryTotalBytes))."
        )
    }

    struct View: SwiftUI.View {
        let machine: MachineState
        let width: Block.Width

        var body: some SwiftUI.View {
            let reading = MachineMemoryBlock.reading(machine)
            StatView(reading: reading, width: width) {
                Meter(value: machine.snapshot.memoryPercent / 100, color: reading.tone.fill, height: 6)
            }
        }
    }

    static func formatGiB(_ bytes: UInt64) -> String {
        let gib = Double(bytes) / 1_073_741_824.0
        if gib >= 10 { return String(format: "%.0f GB", gib) }
        return String(format: "%.1f GB", gib)
    }
}

/// How full one machine's disks are: the fullest as the number, and each disk with its room left.
@MainActor
enum MachineDiskBlock {
    static func tone(_ percent: Double) -> Reading.Tone {
        percent >= 90 ? .out : percent >= 80 ? .tight : .plain
    }

    static func reading(_ machine: MachineState) -> Reading? {
        guard let disk = machine.snapshot.fullestDisk else { return nil }
        let free = MachineMemoryBlock.formatGiB(disk.availableBytes)
        return Reading(
            title: "\(machine.name) Disk",
            value: disk.usedPercent.percent,
            unit: nil,
            barUnit: nil,
            caption: "\(free) free on \(disk.label)",
            tone: tone(disk.usedPercent),
            help: "\(disk.label) on \(machine.name): \(free) free of \(MachineMemoryBlock.formatGiB(disk.totalBytes))."
        )
    }

    struct View: SwiftUI.View {
        let machine: MachineState
        let width: Block.Width

        var body: some SwiftUI.View {
            if let reading = MachineDiskBlock.reading(machine) {
                StatView(reading: reading, width: width) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(machine.snapshot.disks.sorted { $0.usedPercent > $1.usedPercent }.prefix(width == .wide ? 4 : 1)) { disk in
                            if width == .wide, machine.snapshot.disks.count > 1 {
                                HStack(spacing: 6) {
                                    Text(disk.label).font(.caption2).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(verbatim: "\(MachineMemoryBlock.formatGiB(disk.availableBytes)) free")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Meter(value: disk.usedPercent / 100, color: MachineDiskBlock.tone(disk.usedPercent).fill, height: 6)
                        }
                    }
                }
            }
        }
    }
}

/// How fast one machine receives and sends: down as the number, up beside it.
@MainActor
enum MachineNetworkBlock {
    static func reading(_ machine: MachineState) -> Reading? {
        guard let network = machine.snapshot.network else { return nil }
        let down = NetworkRate.format(network.receivedBytesPerSecond)
        let up = NetworkRate.format(network.sentBytesPerSecond)
        return Reading(
            title: "\(machine.name) Network",
            value: "↓ \(down)",
            unit: nil,
            // The menu bar has no caption, so up rides after down there.
            barUnit: " ↑ \(up)",
            caption: "↑ \(up)",
            tone: .plain,
            help: "Network on \(machine.name): \(down) down, \(up) up."
        )
    }

    struct View: SwiftUI.View {
        let machine: MachineState
        let width: Block.Width

        var body: some SwiftUI.View {
            if let reading = MachineNetworkBlock.reading(machine) {
                if width == .wide, let up = reading.caption {
                    // Wide puts up under down, so the title keeps its line in a narrow panel.
                    StatView(reading: reading.withoutCaption, width: width) {
                        Text(verbatim: up)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.top, -8)
                    }
                } else {
                    StatView(reading: reading, width: width) {}
                }
            }
        }
    }
}

private extension Reading {
    var withoutCaption: Reading {
        var reading = self
        reading.caption = nil
        return reading
    }
}

/// Top resource-hungry processes and T3 Code thread worktree breakdown for one machine.
struct MachineProcessesBlock: View {
    let machine: MachineState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !machine.snapshot.t3Threads.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ListTitle(text: "T3 Code Threads · \(machine.name)")
                    ForEach(machine.snapshot.t3Threads.prefix(4)) { thread in
                        HStack(spacing: 6) {
                            Image(systemName: "terminal").font(.caption2).foregroundStyle(Palette.used)
                            Text(thread.project).font(.caption.weight(.medium)).lineLimit(1)
                            Text(String(thread.threadID.prefix(11)))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(verbatim: "\(thread.cpuPercent.percent)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(verbatim: MachineMemoryBlock.formatGiB(thread.memoryBytes))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
            if !machine.snapshot.topCPUProcesses.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ListTitle(text: "Top Processes · \(machine.name)")
                    ForEach(machine.snapshot.topCPUProcesses.prefix(5)) { proc in
                        HStack(spacing: 6) {
                            Text(proc.name).font(.caption).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(verbatim: proc.cpuPercent.percent)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(proc.cpuPercent >= 50 ? Palette.tight : .secondary)
                            Text(verbatim: MachineMemoryBlock.formatGiB(proc.memoryBytes))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }
}
