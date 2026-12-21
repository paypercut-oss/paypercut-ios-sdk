import Foundation

/// Whether to mint a reusable token intent (payment mode) or a token (save / setup / subscription).
/// The session's `mode` decides: payment → `.payment` (→ `token_intent_id`), otherwise `.setup`
/// (→ `token_id`).
public enum TokenizationMode: Sendable {
    case payment
    case setup
}

/// Tokenizes the manual card fields on-device. The concrete implementation owns the card input
/// elements (UIKit, main-actor); this protocol keeps the view model testable and the UIKit
/// dependency out of the core. Not `Sendable` — the implementation is main-actor isolated.
public protocol CardTokenizer {
    /// Tokenizes the currently entered card. `btPublicKey` comes from the elements session.
    func tokenizeCard(btPublicKey: String, mode: TokenizationMode) async throws -> TokenizedCard
}

/// Tokenizes a wallet payment (Apple Pay). The concrete implementation runs PassKit, then tokenizes
/// the encrypted `PKPayment.token.paymentData` on-device.
public protocol WalletTokenizer {
    /// Tokenizes an authorized Apple Pay payment. `applePaymentData` is the full Apple Pay token JSON
    /// (`paymentData` + `paymentMethod` + `transactionIdentifier`); `btPublicKey` and
    /// `merchantRegistrationId` come from the native-app session's Apple Pay wallet. In test mode
    /// (`livemode == false`) a real sandbox token cannot be decrypted, so mock card data is injected
    /// and the registration is not sent.
    func tokenizeApplePay(applePaymentData: Data, btPublicKey: String, merchantRegistrationId: String?, livemode: Bool) async throws -> TokenizedCard
}
