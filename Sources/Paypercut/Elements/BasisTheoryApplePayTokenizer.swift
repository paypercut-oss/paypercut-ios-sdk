import Foundation

/// Tokenizes an authorized Apple Pay payment on-device, then maps the resulting token intent to a
/// normalized `TokenizedCard`.
///
/// The PassKit collection (presenting the sheet, getting `PKPayment`) is the iOS-only coordinator's
/// job; this type is pure HTTP + mapping, so it builds and is unit-tested on any platform.
struct BasisTheoryApplePayTokenizer: WalletTokenizer {
    /// Live tokens go to the production tenant; test tokens to the test tenant, which Basis Theory
    /// requires to use `api.test.basistheory.com`. `baseURLOverride` is a test seam; when set it is
    /// used for both modes.
    static let liveBaseURL = URL(string: "https://api.basistheory.com")!
    static let testBaseURL = URL(string: "https://api.test.basistheory.com")!

    /// Lifetime requested for the Apple Pay resource the vault creates. Without `expires_at` the
    /// vault keeps the resource until the device PAN expires (years). Paypercut reads the resource
    /// only during the authorization attempt; later operations use processor references. 48 hours
    /// covers the confirmation window with margin and matches the vault's longest token-intent
    /// lifetime.
    /// `expires_at` cannot be changed after creation.
    static let walletResourceTTL: TimeInterval = 48 * 60 * 60

    private let baseURLOverride: URL?
    private let session: URLSession
    private let now: () -> Date

    init(baseURL: URL? = nil, session: URLSession = .shared, now: @escaping () -> Date = Date.init) {
        self.baseURLOverride = baseURL
        self.session = session
        self.now = now
    }

    /// ISO 8601 `expires_at` for a resource created now.
    static func expiresAt(from now: Date) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(walletResourceTTL))
    }

    private func baseURL(livemode: Bool) -> URL {
        baseURLOverride ?? (livemode ? Self.liveBaseURL : Self.testBaseURL)
    }

    func tokenizeApplePay(applePaymentData: Data, btPublicKey: String, merchantRegistrationId: String?, livemode: Bool) async throws -> TokenizedCard {
        var token = (try JSONSerialization.jsonObject(with: applePaymentData)) as? [String: Any] ?? [:]

        // In test mode a real sandbox Apple Pay token cannot be decrypted, so replace the encrypted
        // `paymentData.data` with mock card data before tokenizing.
        if !livemode, var paymentData = token["paymentData"] as? [String: Any] {
            paymentData["data"] = Self.mockPaymentDataJSON
            paymentData["version"] = "BasisTheory"
            token["paymentData"] = paymentData
        }

        var request = URLRequest(url: baseURL(livemode: livemode).appendingPathComponent("apple-pay"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(btPublicKey, forHTTPHeaderField: "BT-API-KEY")
        var body: [String: Any] = [
            "apple_payment_data": token,
            "expires_at": Self.expiresAt(from: now()),
        ]
        // The registration selects the merchant's certificate. Test mode sends mock data that no
        // certificate decrypts, so the registration is dropped there.
        if livemode, let merchantRegistrationId, !merchantRegistrationId.isEmpty {
            body["merchant_registration_id"] = merchantRegistrationId
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw PaypercutError.transport(underlying: String(describing: error))
        }
        guard let http = response as? HTTPURLResponse else {
            throw PaypercutError.transport(underlying: "non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            let detail = body.isEmpty ? "" : ": \(body.prefix(500))"
            throw PaypercutError.api(code: nil, serverMessage: "Apple Pay tokenization failed (\(http.statusCode))\(detail)", httpStatus: http.statusCode)
        }

        let decoded: BTApplePayToken
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            // The response wraps the token under `apple_pay`: `{ "apple_pay": { "id": …, "card": … } }`.
            decoded = try decoder.decode(BTApplePayEnvelope.self, from: data).applePay
        } catch {
            throw PaypercutError.decoding(underlying: String(describing: error))
        }
        return Self.map(decoded)
    }

    /// Sandbox Apple Pay mock payment data, JSON-stringified into `paymentData.data`.
    private static let mockPaymentDataJSON: String = {
        let mock: [String: Any] = [
            "applicationPrimaryAccountNumber": "4242424242424242",
            "applicationExpirationDate": "300930",
            "currencyCode": "840",
            "transactionAmount": 1,
            "cardholderName": "Test User",
            "deviceManufacturerIdentifier": "040010030273",
            "paymentDataType": "3DSecure",
            "paymentData": [
                "onlinePaymentCryptogram": "AJkCCReZIncEQFcQBZkiAAAAAAA=",
                "eciIndicator": "7",
            ],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: mock)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }()

    /// Maps an Apple Pay token intent → `TokenizedCard` (card metadata, `wallet = apple_pay`,
    /// `tokenIntentId = id`).
    static func map(_ token: BTApplePayToken) -> TokenizedCard {
        let card = token.card
        return TokenizedCard(
            brand: card?.brand ?? token.brand,
            last4: card?.last4 ?? token.last4,
            bin: card?.bin,
            fingerprint: token.fingerprint ?? card?.fingerprint,
            funding: card?.funding,
            issuer: card?.issuer?.name,
            country: card?.issuerCountry?.alpha2,
            segment: card?.segment,
            expMonth: card?.expirationMonth,
            expYear: card?.expirationYear,
            wallet: "apple_pay",
            tokenIntentId: token.id
        )
    }
}

/// The `/apple-pay` response envelope — the token is nested under `apple_pay`.
struct BTApplePayEnvelope: Decodable {
    let applePay: BTApplePayToken
}

/// Decodes the `/apple-pay` response (decoded with `.convertFromSnakeCase`).
struct BTApplePayToken: Decodable {
    let id: String
    let type: String?
    let brand: String?
    let last4: String?
    let fingerprint: String?
    let card: Card?

    struct Card: Decodable {
        let bin: String?
        let last4: String?
        let brand: String?
        let funding: String?
        let segment: String?
        let fingerprint: String?
        let expirationMonth: Int?
        let expirationYear: Int?
        let issuer: Issuer?
        let issuerCountry: IssuerCountry?
    }

    struct Issuer: Decodable {
        let name: String?
    }

    /// `issuer_country` is sometimes a string, sometimes `{ alpha2, … }`. A bare string is treated as
    /// absent; only the object's `alpha2` is kept.
    struct IssuerCountry: Decodable {
        let alpha2: String?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if (try? container.decode(String.self)) != nil {
                alpha2 = nil
            } else {
                struct Object: Decodable { let alpha2: String? }
                alpha2 = (try? container.decode(Object.self))?.alpha2
            }
        }
    }
}
