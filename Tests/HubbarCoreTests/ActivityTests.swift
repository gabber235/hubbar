import Foundation
import Testing
@testable import HubbarCore

struct ActivityTests {
    func account(_ id: String, served: Int, recent: [Int] = []) -> Account {
        Account(id: AccountID(rawValue: id), provider: .claude, label: id, status: .active, requestsServed: served, recentRequests: recent)
    }

    func snapshot(_ accounts: Account...) -> HubSnapshot {
        HubSnapshot(observedAt: .now, accounts: accounts)
    }

    @Test func firstSnapshotPicksTheMostRecentlyActiveAccount() {
        var activity = Activity()
        activity.observe(snapshot(
            account("a", served: 500, recent: [90, 0, 0]),
            account("b", served: 10, recent: [0, 0, 4]),
        ))
        #expect(activity.busy == AccountID(rawValue: "b"))
    }

    @Test func busyFollowsTheAccountWhoseCountGrew() {
        var activity = Activity()
        activity.observe(snapshot(account("a", served: 100, recent: [5]), account("b", served: 50)))
        #expect(activity.busy == AccountID(rawValue: "a"))

        activity.observe(snapshot(account("a", served: 100, recent: [5]), account("b", served: 53)))
        #expect(activity.busy == AccountID(rawValue: "b"))
    }

    @Test func quietPollKeepsTheLastBusyAccount() {
        var activity = Activity()
        activity.observe(snapshot(account("a", served: 100), account("b", served: 50)))
        activity.observe(snapshot(account("a", served: 100), account("b", served: 51)))
        activity.observe(snapshot(account("a", served: 100), account("b", served: 51)))
        #expect(activity.busy == AccountID(rawValue: "b"))
    }

    @Test func hubRestartResetsCountsWithoutPickingAnAccount() {
        var activity = Activity()
        activity.observe(snapshot(account("a", served: 100), account("b", served: 50)))
        activity.observe(snapshot(account("a", served: 100), account("b", served: 51)))
        // The hub restarted: every counter starts again from zero.
        activity.observe(snapshot(account("a", served: 0), account("b", served: 0)))
        #expect(activity.busy == AccountID(rawValue: "b"))
        activity.observe(snapshot(account("a", served: 2), account("b", served: 0)))
        #expect(activity.busy == AccountID(rawValue: "a"))
    }

    @Test func mostUsedComesFirst() {
        var activity = Activity()
        activity.observe(snapshot(
            account("idle", served: 0, recent: [0, 0]),
            account("light", served: 5, recent: [3, 2]),
            account("heavy", served: 90, recent: [40, 50]),
        ))
        #expect(activity.ordered.map(\.id.rawValue) == ["heavy", "light", "idle"])
    }

    @Test func busyAccountLeadsEvenWhenAnotherWasHeavierEarlier() {
        var activity = Activity()
        activity.observe(snapshot(account("old", served: 90, recent: [90, 0]), account("new", served: 1, recent: [0, 1])))
        activity.observe(snapshot(account("old", served: 90, recent: [90, 0]), account("new", served: 2, recent: [0, 2])))
        #expect(activity.ordered.map(\.id.rawValue) == ["new", "old"])
    }

    @Test func newAccountsAppearAndRemovedOnesDisappear() {
        var activity = Activity()
        activity.observe(snapshot(account("a", served: 1)))
        activity.observe(snapshot(account("a", served: 1), account("c", served: 0)))
        #expect(activity.ordered.map(\.id.rawValue) == ["a", "c"])
        activity.observe(snapshot(account("c", served: 0)))
        #expect(activity.ordered.map(\.id.rawValue) == ["c"])
        #expect(activity.busy == nil)
    }
}
