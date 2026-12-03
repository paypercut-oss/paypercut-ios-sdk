import Foundation

/// Observational lifecycle events (analytics / logging). Never required — the sheet drives its own
/// UI. The terminal outcome arrives via `PaymentMethodResult`, not here.
public enum PaypercutEvent: Sendable {
    /// The session loaded and the sheet is ready.
    case loaded
    /// A payment method is being produced (tokenize + create). Inputs are blocked meanwhile.
    case processing
    /// A payment method was created. `saveForFutureUse` reflects the buyer's save-card opt-in, and is
    /// always `true` in setup and subscription mode.
    case paymentMethodCreated(paymentMethodId: String, type: String, wallet: String?, saveForFutureUse: Bool)
    /// A BLIK code was entered.
    case blikCodeEntered(code: String)
    /// A recoverable or terminal error occurred. `code` is the Paypercut error code when present.
    case error(code: String?, message: String)
    /// The checkout session expired.
    case expired
}
