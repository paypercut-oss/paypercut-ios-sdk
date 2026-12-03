import Foundation

/// Request body for `POST /v1/payment_methods`. Built from an on-device card tokenization.
///
/// `type` is a plain `let` so it always serializes — the API rejects the request if `"type"` is
/// missing. Optional fields are omitted when `nil` (Swift synthesizes `encodeIfPresent`).
struct CreatePaymentMethodRequest: Encodable {
    /// Publishable key — the API authenticates `POST /v1/payment_methods` from the **body** `key`
    /// field (not `?key=`). Injected by `PaymentMethodAPI.create`.
    var key: String? = nil
    /// The customer the payment method belongs to. Injected by `PaymentMethodAPI.create`.
    var customer: String? = nil
    let type: String
    let card: Card
    let billingDetails: BillingDetails?
    let confirmationToken: ConfirmationToken
    /// `payment_method_options[card][three_d_secure]` — the externally-provided 3DS proof (CAVV/ECI)
    /// so the liability shift is applied. Present only when a 3DS challenge produced a proof.
    var paymentMethodOptions: PaymentMethodOptions? = nil

    struct PaymentMethodOptions: Encodable {
        let card: Card
        struct Card: Encodable {
            let threeDSecure: ThreeDSecure
            enum CodingKeys: String, CodingKey { case threeDSecure = "three_d_secure" }
            struct ThreeDSecure: Encodable {
                let cryptogram: String
                let electronicCommerceIndicator: String
                let transactionId: String
                let version: String
            }
        }
    }

    struct Card: Encodable {
        /// The originating confirmation session id, sent as `card[token]`, so the payment method carries
        /// its authenticated 3-D Secure evidence.
        var token: String? = nil
        let brand: String?
        let last4: String?
        let iin: String?
        let fingerprint: String?
        let network: String?
        let funding: String?
        let issuer: String?
        let country: String?
        let segment: String?
        let expMonth: Int?
        let expYear: Int?
        /// Present only for wallet (Apple Pay) methods.
        let wallet: Wallet?

        struct Wallet: Encodable {
            let type: String
            let authMethod: String?
            let tokenSource: TokenSource?

            struct TokenSource: Encodable {
                let type: String?
            }
        }
    }

    struct BillingDetails: Encodable {
        let email: String?
        let name: String?
        var phone: String? = nil
        var address: Address? = nil

        /// `postalCode` encodes to `postal_code` via the client's `.convertToSnakeCase` strategy.
        struct Address: Encodable {
            let line1: String?
            let line2: String?
            let city: String?
            let state: String?
            let postalCode: String?
            let country: String?
        }
    }

    /// Exactly one of these is set: `tokenIntentId` in payment mode, `tokenId` for save/setup/subscription.
    struct ConfirmationToken: Encodable {
        let tokenIntentId: String?
        let tokenId: String?
    }
}

/// Creates reusable payment methods with the merchant's publishable key.
struct PaymentMethodAPI {
    let client: APIClient
    let publishableKey: String
    var customer: String? = nil

    private struct Response: Decodable { let id: String }

    /// `POST /v1/payment_methods` with the publishable key in the **body** → `pm_…`. The key is read
    /// from `body.key`, not `?key=` (unlike `elements/sessions`).
    func create(_ request: CreatePaymentMethodRequest) async throws -> String {
        var body = request
        body.key = publishableKey
        body.customer = customer
        let response: Response = try await client.post("/v1/payment_methods", body: body)
        return response.id
    }
}
