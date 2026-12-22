import Foundation
import Testing
@testable import HubbarCore

struct PoolSimulationTests {
    let start = date("2026-11-16T00:00:00Z")
    let a = AccountID(rawValue: "a")
    let b = AccountID(rawValue: "b")

    /// Flat demand of `perHour` dollars for `hours` hours.
    func flat(_ perHour: Double, hours: Int) -> DemandPaths {
        DemandPaths(slots: (0 ..< hours).map { start + Double($0) * 3600 }, paths: [Array(repeating: perHour, count: hours)])
    }

    func budget(_ id: AccountID, used: Double, resetsIn hours: Double, unseen: Double = 0) -> AccountBudget {
        AccountBudget(id: id, usedPercent: used, resetsAt: start + hours * 3600, windowSeconds: 604_800, dollarsPerPercent: 1, unseenPerHour: unseen)
    }

    @Test func roomLeftAtTheResetIsSpare() {
        // 50 dollars of room, 2 dollars an hour for 10 hours before the reset.
        let outlook = PoolSimulation.run(chain: [("p", [budget(a, used: 50, resetsIn: 10)])], demand: flat(2, hours: 12))[0]
        #expect(outlook.spareAtReset[a] == 30)
        #expect(outlook.runsOutAt == nil)
        #expect(outlook.runOutChance == 0)
    }

    @Test func runsOutWhenEveryMemberIsEmpty() {
        let pool = [budget(a, used: 95, resetsIn: 48), budget(b, used: 90, resetsIn: 48)]
        let outlook = PoolSimulation.run(chain: [("p", pool)], demand: flat(5, hours: 48))[0]
        // 15 dollars of room at 5 an hour: empty in the hour starting at 02:00.
        #expect(outlook.runsOutAt == start + 2 * 3600)
        #expect(outlook.runOutChance == 1)
        #expect(outlook.spareAtReset == [a: 0, b: 0])
    }

    @Test func whatAPoolCannotServeGoesToItsOverflow() {
        let chain = [("main", [budget(a, used: 90, resetsIn: 100)]), ("spare", [budget(b, used: 0, resetsIn: 100)])]
        let outlooks = PoolSimulation.run(chain: chain, demand: flat(5, hours: 10))
        #expect(outlooks[0].runsOutAt == start + 3600)
        #expect(outlooks[1].spareAtReset[b] == 60)
    }

    /// Its week has room, but nothing is served until the short limit is back.
    @Test func aFullShortLimitSendsDemandToTheNextStep() {
        var blocked = budget(a, used: 40, resetsIn: 100)
        blocked.blockedUntil = start + 3 * 3600
        let outlooks = PoolSimulation.run(chain: [("main", [blocked]), ("spare", [budget(b, used: 0, resetsIn: 100)])], demand: flat(5, hours: 10))
        #expect(outlooks[0].spareAtReset[a] == 25)
        #expect(outlooks[1].spareAtReset[b] == 85)
        #expect(outlooks[0].runsOutAt == nil)
    }

    @Test func theAccountThatResetsSoonestIsUsedFirst() {
        let pool = [budget(a, used: 0, resetsIn: 100), budget(b, used: 0, resetsIn: 5)]
        let outlook = PoolSimulation.run(chain: [("p", pool)], demand: flat(10, hours: 5))[0]
        #expect(outlook.spareAtReset[b] == 50)
        #expect(outlook.spareAtReset[a] == 100)
    }

    @Test func eachDayCarriesTheShareOfThePoolItTakes() {
        let utc: Calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return calendar
        }()
        // Two accounts at 1 dollar per percent: 2 dollars is 1% of the pool. 30 hours at 1 dollar.
        let pool = [budget(a, used: 0, resetsIn: 100), budget(b, used: 0, resetsIn: 100)]
        let outlook = PoolSimulation.run(chain: [("p", pool)], demand: flat(1, hours: 30), calendar: utc)[0]
        #expect(outlook.days == [DayOutlook(start: start, usualPercent: 12), DayOutlook(start: start + 86_400, usualPercent: 3)])
    }

    @Test func unseenUseTakesRoomEveryHour() {
        let outlook = PoolSimulation.run(chain: [("p", [budget(a, used: 0, resetsIn: 10, unseen: 3)])], demand: flat(0, hours: 12))[0]
        #expect(outlook.spareAtReset[a] == 70)
    }
}
