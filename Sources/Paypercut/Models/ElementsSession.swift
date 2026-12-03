import Foundation

/// The elements session (`GET /v1/elements/sessions?key=pk`) — carries the public key used for
/// on-device tokenization and the wallet (Apple Pay) configuration. Decoded with
/// `.convertFromSnakeCase`.
public struct ElementsSession: Decodable, Sendable {
    public let paymentDomain: PaymentDomain?
    public let merchant: Merchant?
    /// The account the session was resolved for.
    let accountId: String?
    /// Server-ordered payment methods + wallets for this deferred intent (e.g. `["card", "blik",
    /// "google_pay"]`). Drives the card / BLIK order in the sheet; wallet buttons stay gated by
    /// `payment_domain.wallets.*.status`.
    public let orderedPaymentMethodTypesAndWallets: [String]?

    public struct PaymentDomain: Decodable, Sendable {
        public let walletProvider: WalletProvider?
        public let wallets: Wallets?
    }

    public struct WalletProvider: Decodable, Sendable {
        public let tenantId: String?
        public let publicKey: String?
    }

    public struct Wallets: Decodable, Sendable {
        public let applePay: Wallet?
        public let googlePay: Wallet?
    }

    public struct Wallet: Decodable, Sendable {
        public let status: String?
        public let merchantRef: String?
    }

    public struct Merchant: Decodable, Sendable {
        public let name: String?
        public let country: String?
    }

    /// Public key for on-device tokenization (card + Apple Pay).
    public var btPublicKey: String? { paymentDomain?.walletProvider?.publicKey }
    public var btTenantId: String? { paymentDomain?.walletProvider?.tenantId }
    /// Apple Pay is offerable only when the wallet is active for this merchant.
    public var applePayActive: Bool { paymentDomain?.wallets?.applePay?.status == "active" }
    public var applePayMerchantRef: String? { paymentDomain?.wallets?.applePay?.merchantRef }
    public var merchantName: String? { merchant?.name }
    /// ISO country used to build the `PKPaymentRequest`.
    public var merchantCountry: String? { merchant?.country }

    /// Fails when a connected account was requested but the session belongs to another (or doesn't
    /// say which) account. No check without a requested account.
    func verifyAccount(_ expected: String?) throws {
        guard let expected, accountId != expected else { return }
        throw PaypercutError.api(
            code: "account_mismatch",
            serverMessage: "The payment session belongs to a different account.",
            httpStatus: 0
        )
    }
}
