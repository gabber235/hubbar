import Foundation

/// One running process reported by a `hubbar-node` machine agent.
public struct ProcessMetric: Codable, Hashable, Sendable, Identifiable {
    public var pid: UInt32
    public var name: String
    public var cpuPercent: Double
    public var memoryBytes: UInt64
    /// Project name inferred from a T3 Code worktree path, if any.
    public var project: String?
    /// T3 Code worktree/thread identifier, if any.
    public var t3ThreadID: String?

    public var id: UInt32 { pid }

    public init(pid: UInt32, name: String, cpuPercent: Double, memoryBytes: UInt64, project: String? = nil, t3ThreadID: String? = nil) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.project = project
        self.t3ThreadID = t3ThreadID
    }

    enum CodingKeys: String, CodingKey {
        case pid, name, project
        case cpuPercent = "cpu_percent"
        case memoryBytes = "memory_bytes"
        case t3ThreadID = "t3_thread_id"
    }
}

/// CPU and memory aggregated across every process running inside one T3 Code thread worktree.
public struct ThreadResourceUsage: Codable, Hashable, Sendable, Identifiable {
    public var project: String
    public var threadID: String
    public var cpuPercent: Double
    public var memoryBytes: UInt64
    public var processCount: Int
    public var topProcess: String

    public var id: String { "\(project):\(threadID)" }

    public init(project: String, threadID: String, cpuPercent: Double, memoryBytes: UInt64, processCount: Int, topProcess: String) {
        self.project = project
        self.threadID = threadID
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.processCount = processCount
        self.topProcess = topProcess
    }

    enum CodingKeys: String, CodingKey {
        case project
        case threadID = "thread_id"
        case cpuPercent = "cpu_percent"
        case memoryBytes = "memory_bytes"
        case processCount = "process_count"
        case topProcess = "top_process"
    }
}

/// One live telemetry reading from a physical or virtual machine running `hubbar-node`.
public struct MachineSnapshot: Codable, Hashable, Sendable {
    public var hostname: String
    public var os: String
    public var arch: String
    public var observedAt: Date
    public var uptimeSeconds: UInt64
    public var cpuPercent: Double
    public var cpuCores: Int
    public var load1m: Double
    public var load5m: Double
    public var load15m: Double
    public var memoryUsedBytes: UInt64
    public var memoryTotalBytes: UInt64
    public var swapUsedBytes: UInt64
    public var swapTotalBytes: UInt64
    public var topCPUProcesses: [ProcessMetric]
    public var topMemoryProcesses: [ProcessMetric]
    public var t3Threads: [ThreadResourceUsage]
    /// The disks a person fills, the start disk first; empty from an agent older than disks.
    public var disks: [DiskUsage]
    /// How fast the machine sends and receives; nil from an agent older than network.
    public var network: NetworkRate?
    /// The graphics processors that tell how busy they are; empty from an agent older than this.
    public var gpus: [GPUUsage]

    /// The disk closest to full, which says how much room the machine has left.
    public var fullestDisk: DiskUsage? {
        disks.max { $0.usedPercent < $1.usedPercent }
    }

    public var memoryPercent: Double {
        memoryTotalBytes > 0 ? Double(memoryUsedBytes) / Double(memoryTotalBytes) * 100.0 : 0
    }

    /// How busy the busiest graphics processor is; nil when none tells, which is not the same as idle.
    public var gpuPercent: Double? { gpus.map(\.percent).max() }

    public init(
        hostname: String,
        os: String = "macos",
        arch: String = "aarch64",
        observedAt: Date,
        uptimeSeconds: UInt64 = 0,
        cpuPercent: Double,
        cpuCores: Int = 8,
        load1m: Double = 0,
        load5m: Double = 0,
        load15m: Double = 0,
        memoryUsedBytes: UInt64,
        memoryTotalBytes: UInt64,
        swapUsedBytes: UInt64 = 0,
        swapTotalBytes: UInt64 = 0,
        topCPUProcesses: [ProcessMetric] = [],
        topMemoryProcesses: [ProcessMetric] = [],
        t3Threads: [ThreadResourceUsage] = [],
        disks: [DiskUsage] = [],
        network: NetworkRate? = nil,
        gpus: [GPUUsage] = []
    ) {
        self.hostname = hostname
        self.os = os
        self.arch = arch
        self.observedAt = observedAt
        self.uptimeSeconds = uptimeSeconds
        self.cpuPercent = cpuPercent
        self.cpuCores = cpuCores
        self.load1m = load1m
        self.load5m = load5m
        self.load15m = load15m
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.topCPUProcesses = topCPUProcesses
        self.topMemoryProcesses = topMemoryProcesses
        self.t3Threads = t3Threads
        self.disks = disks
        self.network = network
        self.gpus = gpus
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hostname = try container.decode(String.self, forKey: .hostname)
        os = try container.decode(String.self, forKey: .os)
        arch = try container.decode(String.self, forKey: .arch)
        observedAt = try container.decode(Date.self, forKey: .observedAt)
        uptimeSeconds = try container.decode(UInt64.self, forKey: .uptimeSeconds)
        cpuPercent = try container.decode(Double.self, forKey: .cpuPercent)
        cpuCores = try container.decode(Int.self, forKey: .cpuCores)
        load1m = try container.decode(Double.self, forKey: .load1m)
        load5m = try container.decode(Double.self, forKey: .load5m)
        load15m = try container.decode(Double.self, forKey: .load15m)
        memoryUsedBytes = try container.decode(UInt64.self, forKey: .memoryUsedBytes)
        memoryTotalBytes = try container.decode(UInt64.self, forKey: .memoryTotalBytes)
        swapUsedBytes = try container.decode(UInt64.self, forKey: .swapUsedBytes)
        swapTotalBytes = try container.decode(UInt64.self, forKey: .swapTotalBytes)
        topCPUProcesses = try container.decode([ProcessMetric].self, forKey: .topCPUProcesses)
        topMemoryProcesses = try container.decode([ProcessMetric].self, forKey: .topMemoryProcesses)
        t3Threads = try container.decode([ThreadResourceUsage].self, forKey: .t3Threads)
        disks = try container.decodeIfPresent([DiskUsage].self, forKey: .disks) ?? []
        network = try container.decodeIfPresent(NetworkRate.self, forKey: .network)
        gpus = try container.decodeIfPresent([GPUUsage].self, forKey: .gpus) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case hostname, os, arch, disks, network, gpus
        case observedAt = "observed_at"
        case uptimeSeconds = "uptime_seconds"
        case cpuPercent = "cpu_percent"
        case cpuCores = "cpu_cores"
        case load1m = "load_1m"
        case load5m = "load_5m"
        case load15m = "load_15m"
        case memoryUsedBytes = "memory_used_bytes"
        case memoryTotalBytes = "memory_total_bytes"
        case swapUsedBytes = "swap_used_bytes"
        case swapTotalBytes = "swap_total_bytes"
        case topCPUProcesses = "top_cpu_processes"
        case topMemoryProcesses = "top_memory_processes"
        case t3Threads = "t3_threads"
    }
}

/// How full one disk of a machine is.
public struct DiskUsage: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var mountPoint: String
    public var totalBytes: UInt64
    public var availableBytes: UInt64

    public var id: String { mountPoint }
    public var usedBytes: UInt64 { totalBytes > availableBytes ? totalBytes - availableBytes : 0 }
    public var usedPercent: Double {
        totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) * 100.0 : 0
    }
    /// What a person calls it: the start disk's own name, or the folder it is mounted on.
    public var label: String {
        mountPoint == "/" || name.isEmpty ? (name.isEmpty ? "Start disk" : name) : (mountPoint as NSString).lastPathComponent
    }

    public init(name: String, mountPoint: String, totalBytes: UInt64, availableBytes: UInt64) {
        self.name = name
        self.mountPoint = mountPoint
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
    }

    enum CodingKeys: String, CodingKey {
        case name
        case mountPoint = "mount_point"
        case totalBytes = "total_bytes"
        case availableBytes = "available_bytes"
    }
}

/// How busy one graphics processor of a machine is.
public struct GPUUsage: Codable, Hashable, Sendable {
    public var name: String
    public var percent: Double
    /// Its own memory; nil when it shares that of the machine.
    public var memoryUsedBytes: UInt64?
    public var memoryTotalBytes: UInt64?

    public init(name: String, percent: Double, memoryUsedBytes: UInt64? = nil, memoryTotalBytes: UInt64? = nil) {
        self.name = name
        self.percent = percent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
    }

    enum CodingKeys: String, CodingKey {
        case name, percent
        case memoryUsedBytes = "memory_used_bytes"
        case memoryTotalBytes = "memory_total_bytes"
    }
}

/// How fast one machine sends and receives over its real network interfaces, in bytes a second.
public struct NetworkRate: Codable, Hashable, Sendable {
    public var receivedBytesPerSecond: Double
    public var sentBytesPerSecond: Double

    public init(receivedBytesPerSecond: Double, sentBytesPerSecond: Double) {
        self.receivedBytesPerSecond = receivedBytesPerSecond
        self.sentBytesPerSecond = sentBytesPerSecond
    }

    /// A rate as a person reads it, in steps of a thousand: "0 B/s", "840 KB/s", "9.9 MB/s", "12 MB/s".
    public static func format(_ bytesPerSecond: Double) -> String {
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var value = max(bytesPerSecond, 0)
        var unit = 0
        while value >= 999.5, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        let digits = unit > 0 && value < 9.95 ? "%.1f" : "%.0f"
        return String(format: digits, value) + " " + units[unit]
    }

    enum CodingKeys: String, CodingKey {
        case receivedBytesPerSecond = "received_bytes_per_second"
        case sentBytesPerSecond = "sent_bytes_per_second"
    }
}

/// One historical point returned by `hubbar-node`'s `/v1/history` endpoint.
public struct MachineSample: Codable, Hashable, Sendable {
    public var observedAt: Date
    public var cpuPercent: Double
    public var memoryUsedBytes: UInt64
    public var memoryTotalBytes: UInt64
    public var load1m: Double
    /// The busiest graphics processor; nil when none told.
    public var gpuPercent: Double?

    public var memoryPercent: Double {
        memoryTotalBytes > 0 ? Double(memoryUsedBytes) / Double(memoryTotalBytes) * 100.0 : 0
    }

    public init(observedAt: Date, cpuPercent: Double, memoryUsedBytes: UInt64, memoryTotalBytes: UInt64, load1m: Double = 0, gpuPercent: Double? = nil) {
        self.observedAt = observedAt
        self.cpuPercent = cpuPercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.load1m = load1m
        self.gpuPercent = gpuPercent
    }

    enum CodingKeys: String, CodingKey {
        case observedAt = "observed_at"
        case cpuPercent = "cpu_percent"
        case memoryUsedBytes = "memory_used_bytes"
        case memoryTotalBytes = "memory_total_bytes"
        case load1m = "load_1m"
        case gpuPercent = "gpu_percent"
    }
}

/// Combined live snapshot + historical series for one monitored machine.
public struct MachineState: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var snapshot: MachineSnapshot
    public var history: [MachineSample]
    /// What its agents worked on lately.
    public var runs: [WorkRun]
    /// What its threads wait for.
    public var waiting: [WaitingThread]
    /// Every request its agents made lately. Nil when it can't tell.
    public var requests: [AgentRequest]?

    public init(id: String, name: String? = nil, snapshot: MachineSnapshot, history: [MachineSample] = [], runs: [WorkRun] = [], waiting: [WaitingThread] = [], requests: [AgentRequest]? = nil) {
        self.id = id
        self.name = name?.isEmpty == false ? name! : snapshot.hostname
        self.snapshot = snapshot
        self.history = history
        self.runs = runs
        self.waiting = waiting
        self.requests = requests
    }
}
