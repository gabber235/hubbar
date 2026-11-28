import Foundation
import Testing
@testable import HubbarCore

struct TypicalDaysTests {
    let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Two weeks and a day where every weekday spends 1 dollar at 10:00 and 14:00, and weekend days nothing.
    func history() -> [Date: Double] {
        var hourly: [Date: Double] = [:]
        var day = date("2026-11-02T00:00:00Z") // a Monday
        while day < date("2026-11-17T00:00:00Z") {
            if !utc.isDateInWeekend(day) {
                hourly[day + 10 * 3600] = 1
                hourly[day + 14 * 3600] = 1
            }
            day += 86_400
        }
        return hourly
    }

    @Test func onlyWholeDaysAfterTheStartAndBeforeTodayCount() {
        let days = TypicalDays(hourly: history(), historyStart: date("2026-11-02T08:00:00Z"), now: date("2026-11-16T12:00:00Z"), calendar: utc)
        #expect(days.days.count == 13)
        #expect(days.days.first?.start == date("2026-11-03T00:00:00Z"))
    }

    @Test func replaysWeekdaysOnWeekdaysAndWeekendsOnWeekends() {
        let days = TypicalDays(hourly: history(), historyStart: date("2026-11-02T00:00:00Z"), now: date("2026-11-16T00:00:00Z"), calendar: utc)
        // Monday 16 Nov through Sunday 22 Nov, with no spend so far: the level stays as it was learned.
        let futures = days.paths(from: date("2026-11-16T00:00:00Z"), to: date("2026-11-23T00:00:00Z"), count: 20, windowStart: date("2026-11-16T00:00:00Z"), spentSoFar: 0)
        #expect(futures.slots.count == 168)
        for path in futures.paths {
            #expect(path.reduce(0, +) == 10)
            #expect(path[10] == 1)
            #expect(path[5 * 24 + 10] == 0) // Saturday
        }
    }

    @Test func aBusyWindowNudgesTheLevelUpAFifthOfTheWay() {
        let days = TypicalDays(hourly: history(), historyStart: date("2026-11-02T00:00:00Z"), now: date("2026-11-17T00:00:00Z"), calendar: utc)
        // Monday spent 6 dollars against a typical 2: three times usual, so the level rises to 1.4.
        let futures = days.paths(from: date("2026-11-17T00:00:00Z"), to: date("2026-11-18T00:00:00Z"), count: 5, windowStart: date("2026-11-16T00:00:00Z"), spentSoFar: 6)
        #expect(abs(futures.paths[0].reduce(0, +) - 2.8) < 1e-9)
    }

    @Test func theCurrentHourCountsOnlyItsRest() {
        let days = TypicalDays(hourly: history(), historyStart: date("2026-11-02T00:00:00Z"), now: date("2026-11-16T10:30:00Z"), calendar: utc)
        let futures = days.paths(from: date("2026-11-16T10:30:00Z"), to: date("2026-11-16T12:00:00Z"), count: 1, windowStart: date("2026-11-16T10:30:00Z"), spentSoFar: 0)
        #expect(futures.paths[0] == [0.5, 0])
    }
}
