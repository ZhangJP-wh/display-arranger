import XCTest

final class LinkAttemptBudgetTests: XCTestCase {
    func testLaunchStartsWithThreeRounds() {
        var budget = LinkAttemptBudget()
        XCTAssertEqual(budget.roundsUsed, 0)
        XCTAssertFalse(budget.gaveUp)
        XCTAssertTrue(budget.hasRemainingRounds)
        XCTAssertEqual(LinkAttemptBudget.maxRounds, 3)
        for _ in 0..<3 {
            XCTAssertTrue(budget.startRound())
        }
        XCTAssertFalse(budget.startRound())
    }

    func testClickResetsBudgetAfterExhaustionAndLeftoverTries() {
        var budget = LinkAttemptBudget()
        failRounds(&budget, count: 3)
        XCTAssertTrue(budget.gaveUp)
        XCTAssertFalse(budget.startRound())

        budget.beginUserSession()
        XCTAssertEqual(budget.roundsUsed, 0)
        XCTAssertFalse(budget.gaveUp)
        XCTAssertTrue(budget.hasRemainingRounds)
        XCTAssertTrue(budget.startRound())

        budget.recordFailure()
        XCTAssertEqual(budget.roundsUsed, 1)
        budget.beginUserSession()
        XCTAssertEqual(budget.roundsUsed, 0)
        XCTAssertFalse(budget.gaveUp)
        XCTAssertTrue(budget.startRound())
    }

    func testUnlockDoesNotResetAfterExhaustion() {
        var budget = LinkAttemptBudget()
        failRounds(&budget, count: 3)
        XCTAssertTrue(budget.gaveUp)

        let now = Date()
        budget.openRetryWindow(now: now, duration: 180)
        XCTAssertEqual(budget.retryUntil, .distantPast)
        XCTAssertFalse(budget.shouldRetryAfterScreenChange(now: now.addingTimeInterval(10)))
        XCTAssertFalse(budget.startRound())
        XCTAssertEqual(budget.roundsUsed, 3)
        XCTAssertTrue(budget.gaveUp)
    }

    func testCapIsThreeRounds() {
        var budget = LinkAttemptBudget()
        failRounds(&budget, count: 2)
        XCTAssertFalse(budget.gaveUp)
        XCTAssertTrue(budget.hasRemainingRounds)
        XCTAssertTrue(budget.startRound())
        budget.recordFailure()
        XCTAssertEqual(budget.roundsUsed, 3)
        XCTAssertTrue(budget.gaveUp)
        XCTAssertFalse(budget.hasRemainingRounds)
        XCTAssertFalse(budget.startRound())
        XCTAssertEqual(budget.roundsUsed, 3)
    }

    func testSuccessStopsEarlyWithoutUsingAllRounds() {
        var budget = LinkAttemptBudget()
        XCTAssertTrue(budget.startRound())
        budget.recordSuccess()
        XCTAssertEqual(budget.roundsUsed, 1)
        XCTAssertTrue(budget.succeeded)
        XCTAssertFalse(budget.gaveUp)
        XCTAssertTrue(budget.hasRemainingRounds)
    }

    func testRetryWindowClosedAfterThreeFailures() {
        var budget = LinkAttemptBudget()
        let now = Date()
        budget.openRetryWindow(now: now, duration: 180)
        XCTAssertTrue(budget.shouldRetryAfterScreenChange(now: now.addingTimeInterval(10)))

        failRounds(&budget, count: 3)

        XCTAssertTrue(budget.gaveUp)
        XCTAssertEqual(budget.retryUntil, Date.distantPast)
        XCTAssertFalse(budget.shouldRetryAfterScreenChange(now: now.addingTimeInterval(10)))
        XCTAssertFalse(budget.startRound())
    }

    private func failRounds(_ budget: inout LinkAttemptBudget, count: Int) {
        for _ in 0..<count {
            XCTAssertTrue(budget.startRound())
            budget.recordFailure()
        }
    }
}
