import Foundation

/// Limits how many times one session may call `ensureKeyboardLinked`.
/// One round is one such call, including the inner “open the + menu at most twice”
/// work that already happens inside a single call.
struct LinkAttemptBudget {
    static let maxRounds = 3

    private(set) var roundsUsed = 0
    private(set) var succeeded = false
    private(set) var gaveUp = false
    private(set) var retryUntil = Date.distantPast

    /// Fresh budget when the app launches, or after the user clicks the icon,
    /// chooses 「现在排列」, or chooses 「打开排列页面」.
    /// Unlock auto-arrange must not call this.
    mutating func beginUserSession() {
        roundsUsed = 0
        succeeded = false
        gaveUp = false
    }

    var hasRemainingRounds: Bool {
        !gaveUp && roundsUsed < Self.maxRounds
    }

    /// Consume one round. Returns false when this session has no tries left,
    /// including after three failures have already caused a give-up.
    mutating func startRound() -> Bool {
        guard hasRemainingRounds else { return false }
        roundsUsed += 1
        return true
    }

    mutating func recordSuccess() {
        succeeded = true
    }

    /// After a failed round, give up and close the retry window once the cap is reached.
    mutating func recordFailure() {
        if roundsUsed >= Self.maxRounds {
            gaveUp = true
            retryUntil = .distantPast
        }
    }

    mutating func openRetryWindow(now: Date = Date(), duration: TimeInterval) {
        guard !gaveUp else { return }
        retryUntil = now.addingTimeInterval(duration)
    }

    mutating func closeRetryWindow() {
        retryUntil = .distantPast
    }

    func shouldRetryAfterScreenChange(now: Date = Date()) -> Bool {
        !gaveUp && now < retryUntil
    }
}
