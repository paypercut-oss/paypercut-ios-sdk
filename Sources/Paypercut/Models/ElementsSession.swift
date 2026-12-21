import Foundation

/// The elements session (`GET /v1/elements/sessions?key=pk`) — carries the public key used for
/// on-device tokenization and the wallet configuration. Decoded with `.convertFromSnakeCase`.
public struct ElementsSession: Decodable, Sendable {
    public let paymentDomain: PaymentDomain?
    /// Wallets resolved for this session. In a native-app session (`mobile_app_id`) there is no
    /// payment domain and Apple Pay is returned only here.
    public let wallets: Wallets?
    public let merchant: Merchant?
    /// The account the session was resolved for.
    let accountId: String?
    /// Server-ordered payment methods + wallets for this deferred intent (e.g. `["card", "blik",
    /// "google_pay"]`). Drives the card / BLIK order in the sheet; wallet buttons stay gated by
    /// their own wallet status.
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
        public let tokenization: Tokenization?
    }

    /// The Basis Theory merchant registration that decrypts this wallet's tokens.
    public struct Tokenization: Decodable, Sendable {
        public let registrationId: String?
        public let publicKey: String?
    }

    /// Apple Pay credentials for a native app, resolved from the certificate registered for its
    /// merchant identifier.
    struct NativeApplePay: Equatable, Sendable {
        let merchantIdentifier: String
        let registrationId: String
        let publicKey: String
    }

    public struct Merchant: Decodable, Sendable {
        public let name: String?
        public let country: String?
    }

    /// Public key for on-device tokenization (card + Apple Pay).
    public var btPublicKey: String? { paymentDomain?.walletProvider?.publicKey }
    public var btTenantId: String? { paymentDomain?.walletProvider?.tenantId }
    /// Whether the payment domain's Apple Pay wallet is active. Domain wallets serve web Apple Pay;
    /// the native sheet uses `nativeApplePay(for:)` instead.
    @available(*, deprecated, message: "Native Apple Pay is resolved from the mobile_app_id session.")
    public var applePayActive: Bool { paymentDomain?.wallets?.applePay?.status == "active" }
    @available(*, deprecated, message: "Native Apple Pay is resolved from the mobile_app_id session.")
    public var applePayMerchantRef: String? { paymentDomain?.wallets?.applePay?.merchantRef }

    /// Apple Pay for `merchantIdentifier` from a native-app session: active, issued for that
    /// identifier, and carrying a complete tokenization registration. `nil` otherwise.
    func nativeApplePay(for merchantIdentifier: String) -> NativeApplePay? {
        guard let wallet = wallets?.applePay, wallet.status == "active" else { return nil }
        if let ref = wallet.merchantRef, ref != merchantIdentifier { return nil }
        guard let registrationId = wallet.tokenization?.registrationId, !registrationId.isEmpty,
              let publicKey = wallet.tokenization?.publicKey, !publicKey.isEmpty else { return nil }
        return NativeApplePay(merchantIdentifier: merchantIdentifier, registrationId: registrationId, publicKey: publicKey)
    }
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
