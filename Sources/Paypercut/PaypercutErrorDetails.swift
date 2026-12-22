import Foundation

/// The most recent error the payment sheet showed the buyer, with the technical detail behind it.
/// Read it from `Paypercut.lastError` to log or report a failure; the buyer only sees `message`.
public struct PaypercutErrorDetails: Sendable, Equatable {
    /// Where in the flow the error happened.
    public enum Stage: String, Sendable {
        case sessionLoad = "session_load"
        case confirmationSession = "confirmation_session"
        case tokenization
        case wallet
        case threeDS = "three_d_secure"
        case paymentMethodCreate = "payment_method_create"
    }

    /// The error code also sent on `PaypercutEvent.error`, or `nil` for a network failure.
    public let code: String?
    /// The message the buyer saw.
    public let message: String
    /// The technical reason, for logs and support. Never shown to the buyer and never contains card
    /// data.
    public let detail: String?
    /// The id of the failed Paypercut API request, when the API returned one. Quote it to Paypercut
    /// support.
    public let requestId: String?
    public let stage: Stage

    static let maxDetailLength = 1024

    init(code: String?, message: String, detail: String?, requestId: String?, stage: Stage) {
        self.code = code
        self.message = message
        self.detail = detail.map { String($0.prefix(Self.maxDetailLength)) }
        self.requestId = requestId
        self.stage = stage
    }
}

/// Remembers the request id of the latest failed Paypercut API response, so the error shown to the
/// buyer can reference it.
final class RequestIdTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var lastFailed: String?

    func recordFailure(_ response: HTTPURLResponse) {
        let id = response.value(forHTTPHeaderField: "Request-Id") ?? response.value(forHTTPHeaderField: "X-Request-Id")
        lock.lock()
        lastFailed = id
        lock.unlock()
    }

    /// Returns and clears the latest failed request id.
    func take() -> String? {
        lock.lock()
        defer { lock.unlock() }
        let id = lastFailed
        lastFailed = nil
        return id
    }
}
