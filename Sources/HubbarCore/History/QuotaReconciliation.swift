import Foundation

/// A shadow check on the exchange rate. All Keeper charges count, including
/// those without a local match. Samples and charges must be synced through asOf.
enum QuotaReconciliation: Equatable, Sendable {
    case learning
    case inconsistent
    case stable(dollarsPerPoint: Double)

    static func check(account: AccountID, length: WindowLength, samples: [QuotaSample],
                      keeper: KeeperSnapshot, historyStart: Date, coverage: [ClosedRange<Date>]? = nil) -> Self {
        let readings = samples.filter {
            $0.account == account && $0.window.kind == LimitKind(length) && $0.observedAt <= keeper.asOf
        }
        guard historyStart <= keeper.asOf else { return .learning }
        // Never subtract readings across sleep. Two fragments of a single
        // provider window still count as only one calibration observation.
        var rises: [Calibration.Rise] = []
        let pieces = coverage ?? [historyStart...keeper.asOf]
        for piece in pieces.reversed() {
            let local = readings.filter { piece.contains($0.observedAt) }
            let candidates = Calibration.windowRises(samples: local, historyStart: piece.lowerBound)
            for rise in candidates.reversed() where rise.percent >= Calibration.minimumPercent {
                if rises.contains(where: { abs($0.reset.timeIntervalSince(rise.reset)) < Calibration.sameWindow }) { continue }
                rises.append(rise)
            }
            if rises.count >= 2 { break }
        }
        rises.sort { $0.to > $1.to }
        guard rises.count >= 2 else { return .learning }
        let charges = keeper.events.filter { $0.account == account }
        func spend(_ rise: Calibration.Rise) -> Double {
            charges.lazy.filter { $0.timestamp > rise.from && $0.timestamp <= rise.to }
                .reduce(0) { $0 + $1.dollars }
        }

        // Two independent windows have to agree again after a break. Allow one
        // point of rounding on either rise and modest variation in model mix.
        let latest = rises[0], previous = rises[1]
        let current = spend(latest), prior = spend(previous)
        guard current > 0, prior > 0 else { return .inconsistent }
        let predicted = current * previous.percent / prior
        let rounding = 1 + current / prior
        guard abs(predicted - latest.percent) <= rounding + 0.2 * latest.percent else { return .inconsistent }
        return .stable(dollarsPerPoint: (current + prior) / (latest.percent + previous.percent))
    }
}
