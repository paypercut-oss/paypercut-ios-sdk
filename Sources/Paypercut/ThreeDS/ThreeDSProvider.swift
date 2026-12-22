import Foundation

/// The 3-D Secure authentication proof (from the challenge-result), attached to the payment-method
/// create as `payment_method_options[card][three_d_secure]` so the liability shift is applied.
public struct ThreeDSProof: Sendable, Equatable {
    public let cryptogram: String
    public let electronicCommerceIndicator: String
    public let transactionId: String
    public let version: String
}

/// The outcome of the 3-D Secure step.
public enum ThreeDSOutcome: Sendable {
    /// Frictionless, attempted, or a challenge the buyer completed — proceed to create the payment
    /// method, attaching `proof` when the challenge-result yielded one.
    case authenticated(ThreeDSProof?)
    /// The issuer rejected authentication, or the buyer failed/cancelled the challenge.
    case failed(reason: String)
}

/// The native 3-D Secure session could not be started, for example because the device's 3-D Secure
/// engine doesn't support the protocol version the card negotiated. `detail` is the engine's error
/// text, reported to Paypercut and never shown to the buyer.
struct ThreeDSSessionStartFailure: Error, Equatable {

    static let reason = "elements_three_ds_provider_session_failed"
    static let maxDetailLength = 200

    let detail: String

    init(underlying error: Error) {
        self.detail = String(String(describing: error).prefix(Self.maxDetailLength))
    }

    /// The 3-D Secure protocol version the card negotiated when the device's 3-D Secure engine
    /// rejected it as unsupported (versions below 2.2.0), or `nil` for any other start failure.
    var unsupportedMessageVersion: String? {
        guard detail.range(of: "unsupported message version", options: .caseInsensitive) != nil,
              let range = detail.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression)
        else { return nil }
        return String(detail[range])
    }
    /// The buyer's message: a card whose version can't run in the app needs another card, so retrying
    /// is not suggested.
    var messageKey: String {
        unsupportedMessageVersion == nil ? "ppc.error.threeds" : "ppc.error.threedsVersionUnsupported"
    }

    /// The technical reason for logs, naming the version when it was the cause.
    var reportDetail: String {
        unsupportedMessageVersion.map { "3-D Secure version \($0) is not supported in the app: \(detail)" } ?? detail
    }
}

/// The result of an authenticate call: the outcome plus the provider session id and
/// card brand.
public struct ThreeDSAuthentication: Sendable {
    public let outcome: ThreeDSOutcome
    /// The provider's 3DS session id (`createSession` id), when one was created.
    public let providerSessionId: String?
    /// The network-selected brand from the provider session.
    public let cardBrand: String?

    public init(outcome: ThreeDSOutcome, providerSessionId: String? = nil, cardBrand: String? = nil) {
        self.outcome = outcome
        self.providerSessionId = providerSessionId
        self.cardBrand = cardBrand
    }
}

/// Abstracts 3-D Secure so the underlying provider can be swapped without touching the
/// card-tokenization flow.
///
/// Runs *after* the card is tokenized and *before* the payment method is created: it takes the token
/// or token-intent id, runs the 3DS session + authentication, and presents the ACS challenge if the
/// issuer mandates one. Implementations own their SDK + any challenge UI, keeping the view model free
/// of provider specifics.
public protocol ThreeDSProvider: Sendable {
    /// Authenticate the tokenized card. Exactly one of `tokenId` / `tokenIntentId` is set — payment mode
    /// yields a token **intent**, setup yields a **token**; the 3DS session must be created with the
    /// matching field (a token-intent id cannot be used as a token id). A declined/failed auth is
    /// `.failed`, not a throw. `threeDSSessionId` is passed to the authentication endpoint for the
    /// current 3DS session. `requestChallenge` forces a challenge preference — set it on a step-up
    /// retrigger.
    func authenticate(tokenId: String?, tokenIntentId: String?, cardBrand: String?, btPublicKey: String, livemode: Bool, cardholderName: String?, cardholderEmail: String?, threeDSSessionId: String?, requestChallenge: Bool) async throws -> ThreeDSAuthentication
}

/// Purchase + cardholder context for a 3-D Secure authentication, sent as the
/// `x-paypercut-3ds-context` header: UTF-8 JSON, base64url-encoded without padding. Nil and empty
/// values are omitted.
struct ThreeDSContext: Encodable, Equatable {
    let v = 1
    let cardBrand: String?
    let amount: Int?
    let currency: String?
    let currencyScale: Int?
    let cardholderName: String?
    let cardholderEmail: String?
    let threeDSSessionId: String?
    let challengePreference: String?

    init(
        cardBrand: String?,
        amount: Int?,
        currency: String?,
        currencyScale: Int?,
        cardholderName: String?,
        cardholderEmail: String?,
        threeDSSessionId: String?,
        forceChallenge: Bool
    ) {
        self.cardBrand = Self.nonEmpty(cardBrand)
        self.amount = amount
        self.currency = Self.nonEmpty(currency)
        self.currencyScale = currencyScale
        self.cardholderName = Self.nonEmpty(cardholderName)
        self.cardholderEmail = Self.nonEmpty(cardholderEmail)
        self.threeDSSessionId = Self.nonEmpty(threeDSSessionId)
        self.challengePreference = forceChallenge ? "challenge-requested" : nil
    }

    enum CodingKeys: String, CodingKey {
        case v
        case cardBrand = "card_brand"
        case amount
        case currency
        case currencyScale = "currency_scale"
        case cardholderName = "cardholder_name"
        case cardholderEmail = "cardholder_email"
        case threeDSSessionId = "three_ds_session_id"
        case challengePreference = "challenge_preference"
    }

    func headerValue() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

/// Headers for the 3-D Secure authentication request.
func threeDSAuthenticationHeaders(merchantKey: String, account: String?, context: ThreeDSContext) throws -> [String: String] {
    threeDSChallengeResultHeaders(merchantKey: merchantKey, account: account)
        .merging([PaypercutHeaders.threeDSContext: try context.headerValue()]) { _, new in new }
}

/// Headers for the 3-D Secure challenge-result request.
func threeDSChallengeResultHeaders(merchantKey: String, account: String?) -> [String: String] {
    [PaypercutHeaders.publishableKey: merchantKey].merging(PaypercutHeaders.account(account)) { _, new in new }
}
