import Foundation

/// How the collected card is prepared. `payment` charges now; `setup` and `subscription` prepare the
/// card for future use (they derive off-session future usage). Mirrors the Android SDK's `PaymentMode`.
public enum PaymentMode: String, Sendable {
    case payment
    case setup
    case subscription

    /// Whether the card is always saved for reuse in this mode, so a created payment method reports
    /// `saveForFutureUse = true` regardless of the save-card checkbox.
    var savesCardForFutureUse: Bool {
        switch self {
        case .payment: return false
        case .setup, .subscription: return true
        }
    }
}


public enum BillingAddressCollection: String, Sendable {
    case auto
    case required
}


public enum SubmitType: String, Sendable {
    case auto
    case pay
    case book
    case donate
    case subscribe
}
