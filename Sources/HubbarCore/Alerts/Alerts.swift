import Foundation

extension Config.Budget {
    /// When a budget says it may run out before its reset.
    public struct Alert: Codable, Equatable, Sendable {
        public var enabled: Bool
        /// How likely running out must be, from 0 to 1.
        public var chance: Double

        public init(enabled: Bool = true, chance: Double = 0.5) {
            self.enabled = enabled
            self.chance = chance
        }

        /// On, once running out is more likely than not.
        public static let standard = Alert()
    }

    /// The alert this budget uses: its own, or the standard one.
    public var shownAlert: Alert {
        alert ?? .standard
    }
}

extension SourceConfig {
    /// The CPU percent a machine has to stay above to alert; nil when that alert is off.
    public var alertCPU: Double? { percent("alertCPU") }
    /// The memory percent a machine has to stay above to alert; nil when that alert is off.
    public var alertMemory: Double? { percent("alertMemory") }
    /// How full a machine's fullest disk may get before it alerts; nil when that alert is off.
    public var alertDisk: Double? { percent("alertDisk") }

    private func percent(_ key: String) -> Double? {
        guard let value = options[key].flatMap(Double.init), value > 0, value <= 100 else { return nil }
        return value
    }
}

/// Something that wants the person's attention now: a budget that may run out before its reset,
/// or a machine that stayed busy too long.
public struct StudioAlert: Hashable, Sendable, Identifiable {
    public enum Subject: Hashable, Sendable {
        case budget(String)
        case machine(String)
    }

    /// Stays the same while the same thing is on alert, so it is told once.
    public var id: String
    public var subject: Subject
    public var title: String
    public var detail: String

    public init(id: String, subject: Subject, title: String, detail: String) {
        self.id = id
        self.subject = subject
        self.title = title
        self.detail = detail
    }
}

/// The alert rules, as plain functions of what hubbar knows now. An alert that is on stays on until
/// its number drops a little under the bar, so a value that wavers around the bar is told once.
public enum AlertWatch {
    /// How long a machine has to stay above its bar.
    public static let machineSpan: TimeInterval = 600
    /// How far under the bar a budget's chance has to drop before its alert goes off.
    static let budgetEase = 0.1
    /// How many percent under the bar a machine has to drop before its alert goes off.
    static let machineEase = 5.0
    /// How many percent under the bar a disk has to drop before its alert goes off. Disks fill
    /// slowly, so a little is enough.
    static let diskEase = 2.0

    /// Every alert that is on now. `held` holds the ids of alerts that were on before: those stay
    /// on until they clear, and also while what they watch is not known for a moment.
    public static func current(
        budgets: [Config.Budget],
        outlooks: [String: PoolOutlook],
        sources: [SourceConfig],
        machines: [MachineState],
        now: Date,
        held: Set<String> = []
    ) -> [StudioAlert] {
        budgetAlerts(budgets, outlooks: outlooks, held: held) + machineAlerts(sources, machines: machines, now: now, held: held)
    }

    /// The alerts to tell the person about: those that were not on before. Returns them with the
    /// ids to hold for the next look.
    public static func fresh(_ current: [StudioAlert], held: Set<String>) -> (tell: [StudioAlert], held: Set<String>) {
        (current.filter { !held.contains($0.id) }, Set(current.map(\.id)))
    }

    private static func budgetAlerts(_ budgets: [Config.Budget], outlooks: [String: PoolOutlook], held: Set<String>) -> [StudioAlert] {
        var alerts: [StudioAlert] = []
        for budget in budgets where budget.shownAlert.enabled {
            // A budget that hands over to another runs out into it; that budget has its own alert.
            guard let last = budget.steps.indices.last, budget.steps[last].holdsRoom else { continue }
            let id = "budget:\(budget.id)"
            let title = "\(budget.name) may run out before the reset"
            guard let outlook = outlooks[Pool.stepID(budget: budget.id, index: last)] else {
                if held.contains(id) {
                    alerts.append(StudioAlert(id: id, subject: .budget(budget.id), title: title, detail: "Still checking the forecast."))
                }
                continue
            }
            let bar = budget.shownAlert.chance - (held.contains(id) ? budgetEase : 0)
            guard outlook.runOutChance > 0, outlook.runOutChance >= bar else { continue }
            let percent = Int((outlook.runOutChance * 100).rounded())
            alerts.append(StudioAlert(id: id, subject: .budget(budget.id), title: title, detail: "\(percent)% likely, if the rest goes like usual days."))
        }
        return alerts
    }

    private static func machineAlerts(_ sources: [SourceConfig], machines: [MachineState], now: Date, held: Set<String>) -> [StudioAlert] {
        var alerts: [StudioAlert] = []
        for source in sources where source.kind == .machine {
            let machine = machines.first { $0.id == source.id }
            let name = machine?.name ?? source.displayName
            let watched: [(key: String, words: String, bar: Double?, value: (MachineSample) -> Double)] = [
                ("cpu", "CPU", source.alertCPU, \.cpuPercent),
                ("memory", "Memory", source.alertMemory, \.memoryPercent),
            ]
            for watch in watched {
                guard let bar = watch.bar else { continue }
                let id = "machine:\(source.id):\(watch.key)"
                let alert = StudioAlert(
                    id: id,
                    subject: .machine(source.id),
                    title: "\(name) is busy",
                    detail: "\(watch.words) has stayed above \(Int(bar))% for \(Int(machineSpan / 60)) minutes."
                )
                guard let machine else {
                    if held.contains(id) { alerts.append(alert) }
                    continue
                }
                let recent = machine.history
                    .filter { now.timeIntervalSince($0.observedAt) <= machineSpan }
                    .sorted { $0.observedAt < $1.observedAt }
                if held.contains(id) {
                    if let latest = recent.last, watch.value(latest) >= bar - machineEase { alerts.append(alert) }
                } else if let oldest = recent.first,
                          now.timeIntervalSince(oldest.observedAt) >= machineSpan * 0.8,
                          recent.allSatisfy({ watch.value($0) >= bar }) {
                    alerts.append(alert)
                }
            }
            if let alert = diskAlert(source, machine: machine, name: name, held: held) { alerts.append(alert) }
        }
        return alerts
    }

    /// A disk fills slowly and stays full, so its alert looks at the disk now rather than at the
    /// last ten minutes.
    private static func diskAlert(_ source: SourceConfig, machine: MachineState?, name: String, held: Set<String>) -> StudioAlert? {
        guard let bar = source.alertDisk else { return nil }
        let id = "machine:\(source.id):disk"
        guard let machine else {
            return held.contains(id) ? StudioAlert(id: id, subject: .machine(source.id), title: "\(name) is running out of disk", detail: "Still checking its disks.") : nil
        }
        guard let disk = machine.snapshot.fullestDisk,
              disk.usedPercent >= bar - (held.contains(id) ? diskEase : 0) else { return nil }
        let free = ByteCountFormatter.string(fromByteCount: Int64(disk.availableBytes), countStyle: .file)
        return StudioAlert(
            id: id,
            subject: .machine(source.id),
            title: "\(name) is running out of disk",
            detail: "\(disk.label) is \(Int(disk.usedPercent))% full, \(free) left."
        )
    }
}

/// Remembers which alerts are on across launches, so each is told once.
public struct AlertMemory: Sendable {
    public var load: @Sendable () -> Set<String>
    public var save: @Sendable (Set<String>) -> Void

    public init(load: @escaping @Sendable () -> Set<String>, save: @escaping @Sendable (Set<String>) -> Void) {
        self.load = load
        self.save = save
    }

    private static let key = "heldAlerts"
    public static let userDefaults = AlertMemory(
        load: { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) },
        save: { UserDefaults.standard.set($0.sorted(), forKey: key) }
    )
}
