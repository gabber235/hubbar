import Foundation
import HubbarCore
import SwiftUI

/// Something a block can be about.
protocol BlockEntity {
    static var topic: Block.Topic { get }
    /// Its id in a block's subject.
    var key: String { get }
    var name: String { get }
    /// One to three letters for where room is tight.
    var short: String { get }
}

extension BlockEntity {
    var short: String { Pool.initials(name) }
    var subject: Block.Subject { .one(Self.topic, key) }
}

extension Pool: BlockEntity {
    static let topic = Block.Topic.budget
    var key: String { id }
}

extension MachineState: BlockEntity {
    static let topic = Block.Topic.machine
    var key: String { id }

    /// The machines as one: their use weighed by size, the rest added up.
    static func adding(_ machines: [MachineState]) -> MachineState? {
        guard machines.count > 1, let first = machines.first else { return machines.first }
        let snapshots = machines.map(\.snapshot)
        let cores = Double(max(1, snapshots.reduce(0) { $0 + $1.cpuCores }))
        let networks = snapshots.compactMap(\.network)
        let sum = MachineSnapshot(
            hostname: "All machines",
            observedAt: snapshots.map(\.observedAt).min() ?? first.snapshot.observedAt,
            cpuPercent: snapshots.reduce(0) { $0 + $1.cpuPercent * Double($1.cpuCores) } / cores,
            cpuCores: Int(cores),
            load1m: snapshots.reduce(0) { $0 + $1.load1m },
            memoryUsedBytes: snapshots.reduce(0) { $0 + $1.memoryUsedBytes },
            memoryTotalBytes: snapshots.reduce(0) { $0 + $1.memoryTotalBytes },
            topCPUProcesses: snapshots.flatMap(\.topCPUProcesses).sorted { $0.cpuPercent > $1.cpuPercent },
            t3Threads: snapshots.flatMap(\.t3Threads),
            disks: machines.flatMap { machine in
                machine.snapshot.disks.map { DiskUsage(name: "\(machine.name) \($0.label)", mountPoint: "/", totalBytes: $0.totalBytes, availableBytes: $0.availableBytes) }
            },
            network: networks.isEmpty ? nil : NetworkRate(receivedBytesPerSecond: networks.reduce(0) { $0 + $1.receivedBytesPerSecond }, sentBytesPerSecond: networks.reduce(0) { $0 + $1.sentBytesPerSecond })
        )
        // The machines sample at their own moments, so their latest samples line up.
        let length = machines.map(\.history.count).min() ?? 0
        let history = (0 ..< length).map { index in
            let samples = machines.map { $0.history.suffix(length)[$0.history.count - length + index] }
            return MachineSample(
                observedAt: samples[0].observedAt,
                cpuPercent: zip(samples, snapshots).reduce(0) { $0 + $1.0.cpuPercent * Double($1.1.cpuCores) } / cores,
                memoryUsedBytes: samples.reduce(0) { $0 + $1.memoryUsedBytes },
                memoryTotalBytes: samples.reduce(0) { $0 + $1.memoryTotalBytes }
            )
        }
        return MachineState(id: "all", snapshot: sum, history: history)
    }
}

extension CreditSnapshot: BlockEntity {
    static let topic = Block.Topic.credit
    var key: String { sourceID }

    /// The credit accounts as one, everything added up. How long it lasts counts only the
    /// accounts with a balance, since the others never run out.
    static func adding(_ credits: [CreditSnapshot]) -> CreditSnapshot? {
        guard credits.count > 1, let first = credits.first else { return credits.first }
        let prepaid = credits.filter { $0.remainingDollars != nil }
        let remaining = prepaid.isEmpty ? nil : prepaid.reduce(0) { $0 + ($1.remainingDollars ?? 0) }
        let purchased = prepaid.compactMap(\.totalPurchasedDollars)
        let burn = prepaid.compactMap(\.dailyBurnRate).reduce(0, +)
        let rates = credits.compactMap(\.dailyBurnRate)
        let days = Dictionary(credits.flatMap(\.dailySpend).map { ($0.start, $0.dollars) }, uniquingKeysWith: +)
        let parts = Dictionary(credits.flatMap(\.breakdown).map { ($0.id, $0) }) { CreditBreakdownItem(category: $0.category, label: $0.label, dollars: $0.dollars + $1.dollars) }
        return CreditSnapshot(
            sourceID: "all", provider: first.provider, name: "All credits",
            observedAt: credits.map(\.observedAt).min() ?? first.observedAt,
            remainingDollars: remaining,
            totalPurchasedDollars: purchased.count == prepaid.count && !purchased.isEmpty ? purchased.reduce(0, +) : nil,
            spentTodayDollars: credits.reduce(0) { $0 + $1.spentTodayDollars },
            spent30dDollars: credits.reduce(0) { $0 + $1.spent30dDollars },
            dailySpend: days.sorted { $0.key < $1.key }.map { CreditDaySpend(start: $0.key, dollars: $0.value) },
            breakdown: parts.values.sorted { ($1.dollars, $0.label) < ($0.dollars, $1.label) },
            dailyBurnRate: rates.isEmpty ? nil : rates.reduce(0, +),
            runwayDays: remaining.flatMap { burn > 0 ? $0 / burn : nil }
        )
    }
}

extension Account: BlockEntity {
    static let topic = Block.Topic.account
    var key: String { id.rawValue }
    var name: String { shortName }
}

extension [any BlockEntity] {
    /// A short name for each, by key, that tells them apart: the usual one, and where two would
    /// read the same, more letters of the last word: "MSt" and "MSe".
    var shortNames: [String: String] {
        var names = Dictionary(map { ($0.key, $0.short) }) { first, _ in first }
        for (short, same) in Dictionary(grouping: self, by: \.short) where same.count > 1 {
            let longer = (2 ... 4).lazy.map { count in same.map { Self.short($0.name, last: count) } }.first { Set($0).count == same.count }
            for (index, entity) in same.enumerated() { names[entity.key] = longer?[index] ?? "\(short)\(index + 1)" }
        }
        return names
    }

    private static func short(_ name: String, last count: Int) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        return Pool.initials(words.dropLast().suffix(2).joined(separator: " ")) + String(words.last?.prefix(count) ?? "").capitalized
    }
}

extension MenuContent {
    /// Every one a list about `topic` has a row for.
    func entities(_ topic: Block.Topic) -> [any BlockEntity] {
        switch topic {
        case .budget: budgetRows
        case .machine: machines
        case .credit: credits
        case .account: accounts
        }
    }

    /// Whom a block about `subject` shows; empty when there is no such one.
    func entities(_ subject: Block.Subject) -> [any BlockEntity] {
        switch subject {
        case .follow(.budget): Array([pools.first { pool in busy.map(pool.accounts.contains) ?? false } ?? pools.first].compactMap(\.self))
        case .follow(.account): Array([busyAccount ?? accounts.first].compactMap(\.self))
        case let .follow(topic): Array(entities(topic).prefix(1))
        case let .one(.budget, id): pools.filter { $0.id == id }
        case let .one(topic, id): entities(topic).filter { $0.key == id }
        case let .each(topic): entities(topic)
        case .all(.machine): Array([MachineState.adding(machines)].compactMap(\.self))
        case .all(.credit): Array([CreditSnapshot.adding(credits)].compactMap(\.self))
        // Quotas are shares of different sizes, so adding them up says nothing.
        case .all(.budget), .all(.account), .unknown: []
        }
    }
}
