import Foundation

enum RetryPolicy {
    static let maxAttempts = 4
    static let backoffSeconds: [TimeInterval] = [10, 30, 60]

    static func shouldRetry(isAuthorizationFailure: Bool, attempt: Int) -> Bool {
        !isAuthorizationFailure && attempt < maxAttempts
    }

    static func delay(afterAttempt attempt: Int) -> TimeInterval? {
        guard attempt >= 1, attempt <= backoffSeconds.count else { return nil }
        return backoffSeconds[attempt - 1]
    }
}
