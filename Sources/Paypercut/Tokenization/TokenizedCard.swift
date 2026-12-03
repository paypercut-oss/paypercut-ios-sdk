import Foundation

/// A normalized card produced by any tokenizer (manual card or Apple Pay). The PAN is captured
/// on-device during tokenization and never lives here — only the resulting token reference plus
/// non-sensitive metadata.
///
/// Exactly one of `tokenIntentId` / `tokenId` is set: `tokenIntentId` in payment mode, `tokenId`
/// for save / setup / subscription. Unknown card details are `nil` — placeholder values (blank,
/// `"unknown"`, `"****"`, a zero expiry) are dropped on init.
public struct TokenizedCard: Sendable, Equatable {
    public var brand: String?
    public var last4: String?
    /// Card BIN / IIN (first 6–8 digits) — not sensitive on its own.
    public var bin: String?
    public var fingerprint: String?
    public var network: String?
    public var funding: String?
    public var issuer: String?
    /// ISO alpha-2 issuer country.
    public var country: String?
    public var segment: String?
    public var expMonth: Int?
    public var expYear: Int?
    /// `"apple_pay"` for a wallet method, `nil` for a manual card.
    public var wallet: String?
    /// Whether the issuer flagged the card as requiring Strong Customer Authentication. Gates 3DS.
    public var scaRequired: Bool
    public var tokenIntentId: String?
    public var tokenId: String?

    /// The token id 3-D Secure runs against — the token intent (payment mode) or the token (setup).
    public var threeDSTokenId: String? { tokenIntentId ?? tokenId }

    public init(
        brand: String? = nil,
        last4: String? = nil,
        bin: String? = nil,
        fingerprint: String? = nil,
        network: String? = nil,
        funding: String? = nil,
        issuer: String? = nil,
        country: String? = nil,
        segment: String? = nil,
        expMonth: Int? = nil,
        expYear: Int? = nil,
        wallet: String? = nil,
        scaRequired: Bool = false,
        tokenIntentId: String? = nil,
        tokenId: String? = nil
    ) {
        self.brand = Self.known(brand)
        self.last4 = Self.known(last4)
        self.bin = Self.known(bin)
        self.fingerprint = Self.known(fingerprint)
        self.network = Self.known(network)
        self.funding = Self.known(funding)
        self.issuer = Self.known(issuer)
        self.country = Self.known(country)
        self.segment = Self.known(segment)
        self.expMonth = Self.known(expMonth)
        self.expYear = Self.known(expYear)
        self.wallet = wallet
        self.scaRequired = scaRequired
        self.tokenIntentId = tokenIntentId
        self.tokenId = tokenId
    }

    /// Builds the `POST /v1/payment_methods` body. `iin` carries the BIN; the wallet block is
    /// present only for Apple Pay; billing details are omitted when neither email nor name is set.
    func toCreatePaymentMethodRequest(email: String?, name: String? = nil, threeDSProof: ThreeDSProof? = nil, billingAddress: BillingAddress? = nil, confirmationSessionId: String? = nil) -> CreatePaymentMethodRequest {
        let walletBlock = wallet.map { walletType in
            CreatePaymentMethodRequest.Card.Wallet(type: walletType, authMethod: nil, tokenSource: nil)
        }
        let addressBlock: CreatePaymentMethodRequest.BillingDetails.Address? = (billingAddress?.isEmpty == false)
            ? .init(
                line1: billingAddress?.line1, line2: billingAddress?.line2, city: billingAddress?.city,
                state: billingAddress?.state, postalCode: billingAddress?.postalCode, country: billingAddress?.country
            )
            : nil
        let billing: CreatePaymentMethodRequest.BillingDetails?
        if email != nil || name != nil || addressBlock != nil {
            billing = .init(email: email, name: name, phone: nil, address: addressBlock)
        } else {
            billing = nil
        }
        let methodOptions = threeDSProof.map { proof in
            CreatePaymentMethodRequest.PaymentMethodOptions(
                card: .init(threeDSecure: .init(
                    cryptogram: proof.cryptogram,
                    electronicCommerceIndicator: proof.electronicCommerceIndicator,
                    transactionId: proof.transactionId,
                    version: proof.version
                ))
            )
        }
        return CreatePaymentMethodRequest(
            type: "card",
            card: .init(
                token: confirmationSessionId,
                brand: brand,
                last4: last4,
                iin: bin,
                fingerprint: fingerprint,
                network: network,
                funding: funding,
                issuer: issuer,
                country: country,
                segment: segment,
                expMonth: expMonth,
                expYear: expYear,
                wallet: walletBlock
            ),
            billingDetails: billing,
            confirmationToken: .init(tokenIntentId: tokenIntentId, tokenId: tokenId),
            paymentMethodOptions: methodOptions
        )
    }
}

extension TokenizedCard {
    static func known(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespaces), !trimmed.isEmpty else { return nil }
        if trimmed.lowercased() == "unknown" || trimmed.allSatisfy({ $0 == "*" }) { return nil }
        return trimmed
    }

    static func known(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return value
    }

    /// A card saved as a reusable token. Details the token response carries win; the rest come from
    /// what the card number element reports on-device.
    static func fromToken(id: String?, fingerprint: String?, responseData: [String: Any]?, element: CardElementDetails) -> TokenizedCard {
        func int(_ key: String) -> Int? {
            switch responseData?[key] {
            case let value as Int: return value
            case let value as String: return Int(value)
            default: return nil
            }
        }
        func string(_ key: String) -> String? { known(responseData?[key] as? String) }
        return TokenizedCard(
            brand: string("brand") ?? element.brand,
            last4: string("last4") ?? element.last4,
            bin: string("bin") ?? element.bin,
            fingerprint: fingerprint,
            expMonth: known(int("expiration_month")),
            expYear: known(int("expiration_year")),
            wallet: nil,
            tokenId: id
        )
    }
}

/// Card details the card number element reports on-device. Never the full card number.
struct CardElementDetails: Equatable {
    var brand: String?
    var bin: String?
    var last4: String?
}

