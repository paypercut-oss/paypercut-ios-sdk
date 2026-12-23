import XCTest
@testable import Paypercut

final class ConnectedAccountTests: XCTestCase {
    private var captured: [URLRequest] = []

    override func tearDown() {
        StubURLProtocol.handler = nil
        captured = []
        super.tearDown()
    }

    private func config(account: String?) -> PaypercutConfig {
        PaypercutConfig(
            publishableKey: "pk_test_platform", account: PaypercutConfig.trimmedAccount(account),
            amount: 4200, currency: "EUR", environment: .customHosts
        )
    }

    private func makeCheckout(account: String?, elements: Data = TestJSON.elements) -> Paypercut {
        StubURLProtocol.makeCheckout(config: config(account: account)) { [unowned self] request in
            captured.append(request)
            return (200, Self.responseBody(for: request, elements: elements))
        }
    }

    private static let paymentMethodRequest = CreatePaymentMethodRequest(
        type: "card",
        card: .init(
            brand: "visa", last4: "4242", iin: nil, fingerprint: nil, network: nil,
            funding: nil, issuer: nil, country: nil, segment: nil,
            expMonth: 12, expYear: 2030, wallet: nil
        ),
        billingDetails: nil,
        confirmationToken: .init(tokenIntentId: "ti_1", tokenId: nil)
    )

    private static func responseBody(for request: URLRequest, elements: Data) -> Data {
        let path = request.url?.path ?? ""
        if path == "/v1/elements/sessions" { return elements }
        if path.hasSuffix("/refresh") || path.hasSuffix("/status") {
            return Data(#"{"id":"3ds_1","status":"succeeded"}"#.utf8)
        }
        if path.hasSuffix("/events") { return Data() }
        return Data(#"{"id":"id_1"}"#.utf8)
    }

    private static func elements(accountId: String?) -> Data {
        let accountField = accountId.map { #""account_id": "\#($0)", "# } ?? ""
        return Data("""
        { \(accountField)"payment_domain": { "wallet_provider": { "tenant_id": "ten_1", "public_key": "key_test_bt" } },
          "merchant": { "name": "Demo Store", "country": "PL" } }
        """.utf8)
    }

    private func assertEveryRequest(hasAccount expected: String?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(captured.isEmpty, "no requests captured", file: file, line: line)
        for request in captured {
            XCTAssertEqual(
                request.value(forHTTPHeaderField: PaypercutHeaders.account), expected,
                "\(request.httpMethod ?? "") \(request.url?.path ?? "")", file: file, line: line
            )
        }
    }

    private func exerciseConfirmationSessionAPI(_ api: ConfirmationSessionAPI) async throws {
        _ = try await api.create(amount: 4200, currency: "EUR", customer: nil, wallet: nil)
        try await api.sendTokenizationFailed(confirmationSessionId: "cs_1", wallet: nil, errorMessage: "boom")
        _ = try await api.createThreeDSSession(confirmationSessionId: "cs_1")
        _ = try await api.createThreeDSSession(paymentIntentId: "pi_1")
        _ = try await api.refreshThreeDSSession(threeDSSessionId: "3ds_1", idempotencyKey: "idem_1")
        _ = try await api.getThreeDSSessionStatus(threeDSSessionId: "3ds_1")
    }

    // MARK: - Header names

    func testHeaderNames() {
        XCTAssertEqual(PaypercutHeaders.account, "Paypercut-Account")
        XCTAssertEqual(PaypercutHeaders.publishableKey, "x-paypercut-key")
        XCTAssertEqual(PaypercutHeaders.threeDSContext, "x-paypercut-3ds-context")
        XCTAssertEqual(PaypercutHeaders.sdkVersion, "X-Paypercut-SDK-Version")
        XCTAssertEqual(PaypercutHeaders.sdkPlatform, "X-Paypercut-SDK-Platform")
    }

    // MARK: - Config: account normalization

    func testAccountDefaultsToNil() {
        XCTAssertNil(PaypercutConfig(publishableKey: "pk_test_1", amount: 100, currency: "EUR").account)
    }

    func testConvenienceInitCarriesAccount() {
        let checkout = Paypercut(publishableKey: "pk_test_1", account: "acct_123", amount: 100, currency: "EUR")
        XCTAssertEqual(checkout.config.account, "acct_123")
    }

    private let asciiMessage = PaypercutConfig.InvalidAccount(message: "account must contain only printable ASCII characters")
    private let whitespaceMessage = PaypercutConfig.InvalidAccount(message: "account must not have surrounding whitespace")

    func testConfigRejectsUntrimmedAccount() {
        for value in [" acc_1 ", "acc_1 ", "\tacc_1", "acc_1\r\n", " "] {
            XCTAssertEqual(PaypercutConfig.accountValidationError(value), whitespaceMessage, value.debugDescription)
        }
    }

    func testConfigAcceptsCleanAccount() {
        for value in [nil, "", "acc_1"] as [String?] {
            XCTAssertNil(PaypercutConfig.accountValidationError(value), String(describing: value))
        }
        XCTAssertEqual(PaypercutConfig(publishableKey: "pk_test_1", account: "acc_1", amount: 100, currency: "EUR").account, "acc_1")
        XCTAssertEqual(PaypercutConfig(publishableKey: "pk_test_1", account: "", amount: 100, currency: "EUR").account, "")
    }

    func testConvenienceInitTrimsAccount() {
        XCTAssertEqual(Paypercut(publishableKey: "pk_test_1", account: " acc_1 ", amount: 100, currency: "EUR").config.account, "acc_1")
        XCTAssertEqual(Paypercut(publishableKey: "pk_test_1", account: "\t\nacc_1\r\n", amount: 100, currency: "EUR").config.account, "acc_1")
        XCTAssertEqual(Paypercut(publishableKey: "pk_test_1", account: " \t\n ", amount: 100, currency: "EUR").config.account, "")
        XCTAssertNil(Paypercut(publishableKey: "pk_test_1", amount: 100, currency: "EUR").config.account)
    }

    func testPrintableASCIIAccountIsKeptVerbatim() {
        let punctuation = "acc_1-2.3:4/5+6=7 ~!@#$%^&*()[]{}|;'\",<>?`"
        XCTAssertEqual(config(account: punctuation).account, punctuation)
        let long = String(repeating: "a", count: 1000)
        XCTAssertEqual(config(account: long).account, long)
    }

    func testNonASCIIAccountIsRejectedOnBothPaths() {
        for value in ["acc_é", "acc_😀", "acc\u{00A0}1", "acc\u{0007}", "\u{00A0}acc_1"] {
            XCTAssertEqual(PaypercutConfig.accountValidationError(value), asciiMessage, "config: \(value.debugDescription)")
            let trimmed = PaypercutConfig.trimmedAccount(" \(value) ")
            XCTAssertEqual(PaypercutConfig.accountValidationError(trimmed), asciiMessage, "convenience: \(value.debugDescription)")
        }
    }

    func testNonASCIIIsReportedBeforeWhitespace() {
        XCTAssertEqual(PaypercutConfig.accountValidationError(" acc_é "), asciiMessage)
    }

    // MARK: - API requests: account + SDK headers

    func testElementsSessionAndPaymentMethodSendAccountHeader() async throws {
        let checkout = makeCheckout(account: "acct_123")
        _ = try await checkout.elementsSessionAPI().fetch(currency: "EUR", amount: 4200)
        _ = try await checkout.paymentMethodAPI().create(Self.paymentMethodRequest)
        XCTAssertEqual(captured.map(\.httpMethod), ["GET", "POST"])
        assertEveryRequest(hasAccount: "acct_123")
    }

    func testAPIClientOmitsAccountHeaderWhenNil() async throws {
        let checkout = makeCheckout(account: nil)
        _ = try await checkout.elementsSessionAPI().fetch(currency: "EUR", amount: 4200)
        _ = try await checkout.paymentMethodAPI().create(Self.paymentMethodRequest)
        XCTAssertEqual(captured.count, 2)
        assertEveryRequest(hasAccount: nil)
    }

    func testBlankAccountIsSentAsEmptyHeader() async throws {
        let checkout = makeCheckout(account: "   ")
        _ = try await checkout.paymentMethodAPI().create(Self.paymentMethodRequest)
        assertEveryRequest(hasAccount: "")
    }

    func testPunctuationAndLongAccountAreSentVerbatim() async throws {
        for value in ["acc_1-2.3:4/5+6=7 ~!@#$%", String(repeating: "x", count: 1000)] {
            captured = []
            let checkout = makeCheckout(account: value)
            _ = try await checkout.paymentMethodAPI().create(Self.paymentMethodRequest)
            assertEveryRequest(hasAccount: value)
        }
    }

    func testConfirmationSessionRequestsSendAccountHeader() async throws {
        try await exerciseConfirmationSessionAPI(makeCheckout(account: "acct_123").confirmationSessionAPI())
        XCTAssertEqual(captured.count, 6)
        assertEveryRequest(hasAccount: "acct_123")
    }

    func testConfirmationSessionRequestsOmitAccountHeaderWhenNil() async throws {
        try await exerciseConfirmationSessionAPI(makeCheckout(account: nil).confirmationSessionAPI())
        XCTAssertEqual(captured.count, 6)
        assertEveryRequest(hasAccount: nil)
    }

    func testConfirmationSessionKeepsIdempotencyKeyAlongsideAccount() async throws {
        _ = try await makeCheckout(account: "acct_123").confirmationSessionAPI()
            .refreshThreeDSSession(threeDSSessionId: "3ds_1", idempotencyKey: "idem_1")
        XCTAssertEqual(captured.first?.value(forHTTPHeaderField: "Idempotency-Key"), "idem_1")
        XCTAssertEqual(captured.first?.value(forHTTPHeaderField: PaypercutHeaders.account), "acct_123")
    }

    func testSDKHeadersOnEveryAPIRequest() async throws {
        let checkout = makeCheckout(account: nil)
        _ = try await checkout.elementsSessionAPI().fetch(currency: "EUR", amount: 4200)
        _ = try await checkout.paymentMethodAPI().create(Self.paymentMethodRequest)
        try await exerciseConfirmationSessionAPI(checkout.confirmationSessionAPI())
        XCTAssertEqual(captured.count, 8)
        for request in captured {
            XCTAssertEqual(request.value(forHTTPHeaderField: PaypercutHeaders.sdkVersion), PaypercutSDK.version)
            XCTAssertEqual(request.value(forHTTPHeaderField: PaypercutHeaders.sdkPlatform), "ios")
            let paypercutHeaders = (request.allHTTPHeaderFields ?? [:]).keys.filter { $0.lowercased().hasPrefix("x-paypercut") }
            XCTAssertEqual(Set(paypercutHeaders), [PaypercutHeaders.sdkVersion, PaypercutHeaders.sdkPlatform], request.url?.path ?? "")
        }
        XCTAssertFalse(PaypercutSDK.version.isEmpty)
    }

    // MARK: - Elements session account check

    @MainActor
    private func loadState(account: String?, accountId: String?) async -> (PaymentSheetState, [PaypercutEvent]) {
        var events: [PaypercutEvent] = []
        let vm = PaymentSheetViewModel(
            checkout: makeCheckout(account: account, elements: Self.elements(accountId: accountId)),
            cardTokenizer: FakeCardTokenizer(),
            walletTokenizer: nil,
            onEvent: { events.append($0) },
            onResult: { _ in }
        )
        await vm.load()
        return (vm.state, events)
    }

    @MainActor
    private func assertAccountMismatch(account: String?, accountId: String?, file: StaticString = #filePath, line: UInt = #line) async {
        let (state, events) = await loadState(account: account, accountId: accountId)
        let message = "Something went wrong. Please try again.\nRef: account_mismatch"
        guard case let .result(.failed(shown)) = state else {
            return XCTFail("expected failed, got \(state)", file: file, line: line)
        }
        XCTAssertEqual(shown, message, file: file, line: line)
        XCTAssertTrue(events.contains {
            if case let .error(code, eventMessage) = $0 { return code == "account_mismatch" && eventMessage == message }
            return false
        }, file: file, line: line)
    }

    @MainActor
    private func assertLoaded(account: String?, accountId: String?, file: StaticString = #filePath, line: UInt = #line) async {
        let (state, events) = await loadState(account: account, accountId: accountId)
        guard case .ready = state else { return XCTFail("expected ready, got \(state)", file: file, line: line) }
        XCTAssertTrue(events.contains { if case .loaded = $0 { return true }; return false }, file: file, line: line)
    }

    @MainActor func testLoadFailsWhenSessionAccountDiffers() async {
        await assertAccountMismatch(account: "acc_1", accountId: "acc_2")
    }

    @MainActor func testLoadFailsWhenSessionAccountIsMissing() async {
        await assertAccountMismatch(account: "acc_1", accountId: nil)
    }

    @MainActor func testLoadComparesAgainstTrimmedAccount() async {
        await assertLoaded(account: "  acc_1 ", accountId: "acc_1")
    }

    @MainActor func testLoadSucceedsWhenSessionAccountMatches() async {
        await assertLoaded(account: "acc_1", accountId: "acc_1")
    }

    @MainActor func testNoAccountCheckWithoutConfiguredAccount() async {
        await assertLoaded(account: nil, accountId: nil)
        await assertLoaded(account: nil, accountId: "acc_other")
    }

    // MARK: - 3-D Secure retrigger account check

    private func retriggerElementsResult(account: String?, accountId: String?) async -> Result<ElementsSession, Error> {
        let checkout = makeCheckout(account: account, elements: Self.elements(accountId: accountId))
        do { return .success(try await checkout.threeDSElementsSession()) } catch { return .failure(error) }
    }

    private func assertRetriggerMismatch(account: String?, accountId: String?, file: StaticString = #filePath, line: UInt = #line) async {
        guard case let .failure(error) = await retriggerElementsResult(account: account, accountId: accountId),
              case let .api(code, message, _)? = error as? PaypercutError else {
            return XCTFail("expected account_mismatch error", file: file, line: line)
        }
        XCTAssertEqual(code, "account_mismatch", file: file, line: line)
        XCTAssertEqual(message, "The payment session belongs to a different account.", file: file, line: line)
    }

    func testRetriggerFailsWhenSessionAccountDiffers() async {
        await assertRetriggerMismatch(account: "acc_1", accountId: "acc_2")
    }

    func testRetriggerFailsWhenSessionAccountIsMissing() async {
        await assertRetriggerMismatch(account: "acc_1", accountId: nil)
    }

    func testRetriggerSucceedsWhenSessionAccountMatches() async throws {
        let session = try await retriggerElementsResult(account: " acc_1 ", accountId: "acc_1").get()
        XCTAssertEqual(session.btPublicKey, "key_test_bt")
    }

    func testRetriggerSkipsCheckWithoutConfiguredAccount() async throws {
        _ = try await retriggerElementsResult(account: nil, accountId: "acc_other").get()
    }

    // MARK: - 3-D Secure headers

    private func context(
        cardBrand: String? = "visa",
        cardholderName: String? = "Jane",
        cardholderEmail: String? = "jane@example.com",
        threeDSSessionId: String? = "3ds_1",
        forceChallenge: Bool = false
    ) -> ThreeDSContext {
        ThreeDSContext(
            cardBrand: cardBrand, amount: 4200, currency: "EUR", currencyScale: 2,
            cardholderName: cardholderName, cardholderEmail: cardholderEmail,
            threeDSSessionId: threeDSSessionId, forceChallenge: forceChallenge
        )
    }

    private func decode(_ headerValue: String) throws -> [String: Any] {
        var base64 = headerValue.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        let data = try XCTUnwrap(Data(base64Encoded: base64))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testContextRoundTripsAllFields() throws {
        let json = try decode(context(forceChallenge: true).headerValue())
        XCTAssertEqual(json["v"] as? Int, 1)
        XCTAssertEqual(json["card_brand"] as? String, "visa")
        XCTAssertEqual(json["amount"] as? Int, 4200)
        XCTAssertEqual(json["currency"] as? String, "EUR")
        XCTAssertEqual(json["currency_scale"] as? Int, 2)
        XCTAssertEqual(json["cardholder_name"] as? String, "Jane")
        XCTAssertEqual(json["cardholder_email"] as? String, "jane@example.com")
        XCTAssertEqual(json["three_ds_session_id"] as? String, "3ds_1")
        XCTAssertEqual(json["challenge_preference"] as? String, "challenge-requested")
        XCTAssertEqual(json.count, 9)
    }

    func testContextEncodesToExactValue() throws {
        let context = ThreeDSContext(
            cardBrand: "visa", amount: 1000, currency: "EUR", currencyScale: 2,
            cardholderName: "José Müller", cardholderEmail: "j/x@example.com",
            threeDSSessionId: "tds_1", forceChallenge: true
        )
        XCTAssertEqual(
            try context.headerValue(),
            "eyJhbW91bnQiOjEwMDAsImNhcmRfYnJhbmQiOiJ2aXNhIiwiY2FyZGhvbGRlcl9lbWFpbCI6ImoveEBleGFtcGxlLmNvbSIsImNhcmRob2xkZXJfbmFtZSI6Ikpvc8OpIE3DvGxsZXIiLCJjaGFsbGVuZ2VfcHJlZmVyZW5jZSI6ImNoYWxsZW5nZS1yZXF1ZXN0ZWQiLCJjdXJyZW5jeSI6IkVVUiIsImN1cnJlbmN5X3NjYWxlIjoyLCJ0aHJlZV9kc19zZXNzaW9uX2lkIjoidGRzXzEiLCJ2IjoxfQ"
        )
    }

    func testContextKeepsNonASCIINamesUnmodified() throws {
        for name in ["José Müller", "Jane 😀 Doe"] {
            let value = try context(cardholderName: name).headerValue()
            XCTAssertEqual(try decode(value)["cardholder_name"] as? String, name)
        }
    }

    func testContextOmitsNilAndEmptyFields() throws {
        let json = try decode(context(cardBrand: "", cardholderName: nil, cardholderEmail: "", threeDSSessionId: nil).headerValue())
        XCTAssertEqual(Set(json.keys), ["v", "amount", "currency", "currency_scale"])
    }

    func testChallengePreferenceOnlyWhenForced() throws {
        XCTAssertNil(try decode(context(forceChallenge: false).headerValue())["challenge_preference"])
        XCTAssertEqual(try decode(context(forceChallenge: true).headerValue())["challenge_preference"] as? String, "challenge-requested")
    }

    func testContextIsBase64URLWithoutPadding() throws {
        for name in ["a", "ab", "abc", "José Müller", "😀??>>"] {
            let value = try context(cardholderName: name).headerValue()
            XCTAssertNil(value.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")), value)
        }
    }

    func testAuthenticationHeadersAreExactlyKeyAccountAndContext() throws {
        let ctx = context()
        let withAccount = try threeDSAuthenticationHeaders(merchantKey: "pk_test_platform", account: "acc_1", context: ctx)
        XCTAssertEqual(withAccount, [
            "x-paypercut-key": "pk_test_platform",
            "Paypercut-Account": "acc_1",
            "x-paypercut-3ds-context": try ctx.headerValue(),
        ])
        let withoutAccount = try threeDSAuthenticationHeaders(merchantKey: "pk_test_platform", account: nil, context: ctx)
        XCTAssertEqual(Set(withoutAccount.keys), ["x-paypercut-key", "x-paypercut-3ds-context"])
    }

    func testChallengeResultHeadersAreExactlyKeyAndAccount() {
        XCTAssertEqual(
            threeDSChallengeResultHeaders(merchantKey: "pk_test_platform", account: "acc_1"),
            ["x-paypercut-key": "pk_test_platform", "Paypercut-Account": "acc_1"]
        )
        XCTAssertEqual(threeDSChallengeResultHeaders(merchantKey: "pk_test_platform", account: nil), ["x-paypercut-key": "pk_test_platform"])
    }

    func testLegacyThreeDSHeadersAreGone() throws {
        let headers = try threeDSAuthenticationHeaders(merchantKey: "pk", account: "acc_1", context: context(forceChallenge: true))
        for legacy in [
            "x-paypercut-card-brand", "x-paypercut-amount", "x-paypercut-currency", "x-paypercut-currency-scale",
            "x-paypercut-cardholder-name", "x-paypercut-cardholder-email", "x-paypercut-three-ds-session-id",
            "x-paypercut-challenge-preference",
        ] {
            XCTAssertNil(headers[legacy], legacy)
        }
    }
}
