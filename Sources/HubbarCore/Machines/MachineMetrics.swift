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

    public var memoryPercent: Double {
        memoryTotalBytes > 0 ? Double(memoryUsedBytes) / Double(memoryTotalBytes) * 100.0 : 0
    }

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
        t3Threads: [ThreadResourceUsage] = []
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
    }

    enum CodingKeys: String, CodingKey {
        case hostname, os, arch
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

/// One historical point returned by `hubbar-node`'s `/v1/history` endpoint.
public struct MachineSample: Codable, Hashable, Sendable {
    public var observedAt: Date
    public var cpuPercent: Double
    public var memoryUsedBytes: UInt64
    public var memoryTotalBytes: UInt64
    public var load1m: Double

    public var memoryPercent: Double {
        memoryTotalBytes > 0 ? Double(memoryUsedBytes) / Double(memoryTotalBytes) * 100.0 : 0
    }

    public init(observedAt: Date, cpuPercent: Double, memoryUsedBytes: UInt64, memoryTotalBytes: UInt64, load1m: Double = 0) {
        self.observedAt = observedAt
        self.cpuPercent = cpuPercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.load1m = load1m
    }

    enum CodingKeys: String, CodingKey {
        case observedAt = "observed_at"
        case cpuPercent = "cpu_percent"
        case memoryUsedBytes = "memory_used_bytes"
        case memoryTotalBytes = "memory_total_bytes"
        case load1m = "load_1m"
    }
}

/// Combined live snapshot + historical series for one monitored machine.
public struct MachineState: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var snapshot: MachineSnapshot
    public var history: [MachineSample]

    public init(id: String, name: String? = nil, snapshot: MachineSnapshot, history: [MachineSample] = []) {
        self.id = id
        self.name = name?.isEmpty == false ? name! : snapshot.hostname
        self.snapshot = snapshot
        self.history = history
    }
}
