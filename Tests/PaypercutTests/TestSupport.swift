import Foundation
@_spi(PaypercutInternal) @testable import Paypercut

extension PaypercutEnvironment {
    /// Non-production hosts, built through the same validated override internal builds use.
    static let customHosts = try! PaypercutEnvironment.custom(
        bffBaseURL: "https://buy.custom.paypercut.io",
        apiBaseURL: "https://api.custom.paypercut.io"
    )
}

/// A `URLProtocol` that answers requests from an in-memory handler keyed on the URL path — lets the
/// view-model tests drive the real networking stack without hitting the network.
final class StubURLProtocol: URLProtocol {
    /// Maps a request to `(status, jsonBody)`. Tests run serially, so a single static is safe.
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    /// Extra response headers, e.g. a request id. Reset by the tests that set it.
    nonisolated(unsafe) static var responseHeaders: [String: String] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let (status, data) = handler(request)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"].merging(Self.responseHeaders) { $1 }
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension URLRequest {
    /// `URLProtocol` moves a request's body into `httpBodyStream`, so `httpBody` is nil by the time a
    /// stub handler sees it. Drains the stream to recover the sent bytes for assertions.
    var httpBodyData: Data? {
        if let body = httpBody { return body }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data.isEmpty ? nil : data
    }
}

extension StubURLProtocol {
    /// Builds a `Paypercut` (headless) whose networking is served by `handler`. The standard
    /// fixture: card + BLIK, one saved card.
    static func makeCheckout(locale: String? = nil, handler: @escaping (URLRequest) -> (Int, Data)) -> Paypercut {
        let config = PaypercutConfig(
            publishableKey: "pk_test_1",
            amount: 4200,
            currency: "PLN",
            paymentMethodTypes: ["card", "blik"],
            savedPaymentMethods: [
                SavedPaymentMethodInput(id: "pm_saved", brand: "visa", last4: "1234", expMonth: 10, expYear: 2031)
            ],
            environment: .customHosts,
            locale: locale
        )
        return makeCheckout(config: config, handler: handler)
    }

    /// Builds a `Paypercut` from an explicit config (checkout or headless) served by `handler`.
    static func makeCheckout(config: PaypercutConfig, handler: @escaping (URLRequest) -> (Int, Data)) -> Paypercut {
        StubURLProtocol.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return Paypercut(config: config, urlSession: session)
    }
}

/// A `CardTokenizer` returning a canned card (or throwing) — no real tokenization involved.
struct FakeCardTokenizer: CardTokenizer {
    var card: TokenizedCard = TokenizedCard(brand: "visa", last4: "4242", bin: "424242", tokenIntentId: "ti_fake")
    var error: Error?
    func tokenizeCard(btPublicKey: String, mode: TokenizationMode) async throws -> TokenizedCard {
        if let error { throw error }
        return card
    }
}

struct FakeWalletTokenizer: WalletTokenizer {
    /// The credentials of each tokenization call, for assertions.
    final class Calls {
        var values: [(btPublicKey: String, merchantRegistrationId: String?, livemode: Bool)] = []
    }

    var card: TokenizedCard = TokenizedCard(brand: "mastercard", last4: "1111", wallet: "apple_pay", tokenIntentId: "ti_ap")
    var error: Error?
    var calls = Calls()
    func tokenizeApplePay(applePaymentData: Data, btPublicKey: String, merchantRegistrationId: String?, livemode: Bool) async throws -> TokenizedCard {
        calls.values.append((btPublicKey, merchantRegistrationId, livemode))
        if let error { throw error }
        return card
    }
}

extension URLRequest {
    /// Whether this is the native-app (`mobile_app_id`) elements session request.
    var isNativeElementsSession: Bool {
        guard url?.path == "/v1/elements/sessions", let url else { return false }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.contains { $0.name == "mobile_app_id" } ?? false
    }
}

enum TestJSON {
    static func session(
        methodTypes: [String] = ["card", "blik"],
        savedPmId: String? = "pm_saved",
        mode: PaymentMode = .payment,
        paymentMethodSave: String? = nil,
        setupFutureUsage: String? = nil
    ) -> Data {
        let customer: String
        if let savedPmId {
            customer = """
            , "customer": { "id": "cus_1", "payment_methods": [
                { "id": "\(savedPmId)", "type": "card", "card": { "brand": "visa", "last4": "1234", "exp_month": 10, "exp_year": 2031 } }
            ] }
            """
        } else {
            customer = ""
        }
        let savedOptions = paymentMethodSave.map {
            ", \"saved_payment_method_options\": { \"payment_method_save\": \"\($0)\" }"
        } ?? ""
        let paymentIntent = setupFutureUsage.map {
            ", \"payment_intent\": { \"id\": \"pi_1\", \"setup_future_usage\": \"\($0)\" }"
        } ?? ""
        let types = methodTypes.map { "\"\($0)\"" }.joined(separator: ", ")
        return Data("""
        { "id": "cs_1", "amount_total": 4200, "currency": { "iso": "PLN", "scale": 2 },
          "payment_method_types": [\(types)], "status": "open", "mode": "\(mode)"\(savedOptions)\(paymentIntent)\(customer) }
        """.utf8)
    }

    static let elements = Data("""
    { "payment_domain": { "wallet_provider": { "tenant_id": "ten_1", "public_key": "key_test_bt" },
      "wallets": { "apple_pay": { "status": "active", "merchant_ref": "merchant.paypercut" } } },
      "ordered_payment_method_types_and_wallets": ["card", "blik", "apple_pay"],
      "merchant": { "name": "Demo Store", "country": "PL" } }
    """.utf8)

    /// The Apple Pay merchant identifier the tests configure.
    static let applePayMerchantId = "merchant.paypercut"

    /// A native-app elements session (`mobile_app_id`): no payment domain, Apple Pay under top-level
    /// `wallets`, as the API returns it.
    static func nativeElements(
        status: String = "active",
        merchantRef: String? = applePayMerchantId,
        registrationId: String? = "reg_1",
        publicKey: String? = "key_native_bt",
        accountId: String? = nil
    ) -> Data {
        var wallet: [String: Any] = ["status": status]
        if let merchantRef { wallet["merchant_ref"] = merchantRef }
        if status == "active" {
            var tokenization: [String: Any] = [:]
            if let registrationId { tokenization["registration_id"] = registrationId }
            if let publicKey { tokenization["public_key"] = publicKey }
            wallet["tokenization"] = tokenization
        }
        var body: [String: Any] = [
            "wallets": ["apple_pay": wallet],
            "apple_pay_preference": status == "active" ? "enabled" : "disabled",
            "ordered_payment_method_types_and_wallets": status == "active" ? ["card", "apple_pay"] : ["card"],
        ]
        if let accountId { body["account_id"] = accountId }
        return try! JSONSerialization.data(withJSONObject: body)
    }

    static func paymentMethod(id: String) -> Data { Data("{ \"id\": \"\(id)\" }".utf8) }
    /// A created confirmation session; its events endpoint accepts the same body.
    static let confirmationSession = Data(#"{ "id": "cs_test" }"#.utf8)
}
