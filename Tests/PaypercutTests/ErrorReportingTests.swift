import XCTest
@testable import Paypercut

private struct RejectingThreeDSProvider: ThreeDSProvider {
    func authenticate(tokenId: String?, tokenIntentId: String?, cardBrand: String?, btPublicKey: String, livemode: Bool, cardholderName: String?, cardholderEmail: String?, threeDSSessionId: String?, requestChallenge: Bool) async throws -> ThreeDSAuthentication {
        ThreeDSAuthentication(outcome: .failed(reason: "3DS rejected"))
    }
}

@MainActor
final class ErrorReportingTests: XCTestCase {
    private let generic = "Something went wrong. Please try again."
    private var captured: [URLRequest] = []
    private var errors: [(code: String?, message: String)] = []

    override func tearDown() {
        StubURLProtocol.handler = nil
        StubURLProtocol.responseHeaders = [:]
        captured = []
        errors = []
        super.tearDown()
    }

    /// A checkout whose endpoints succeed unless `responses` overrides a path.
    private func makeCheckout(_ responses: [String: (Int, Data)] = [:]) -> Paypercut {
        let config = PaypercutConfig(publishableKey: "pk_test_1", amount: 4200, currency: "EUR", environment: .customHosts)
        return StubURLProtocol.makeCheckout(config: config) { [unowned self] request in
            captured.append(request)
            let path = request.url?.path ?? ""
            if request.isNativeElementsSession { return (200, TestJSON.nativeElements()) }
            if let response = responses[path] { return response }
            switch path {
            case "/v1/elements/sessions": return (200, TestJSON.elements)
            case "/v1/payment_methods": return (201, TestJSON.paymentMethod(id: "pm_1"))
            default: return (200, Data(#"{"id":"id_1"}"#.utf8))
            }
        }
    }

    private func makeViewModel(
        _ checkout: Paypercut,
        cardTokenizer: CardTokenizer = FakeCardTokenizer(),
        walletTokenizer: WalletTokenizer? = FakeWalletTokenizer(),
        threeDSProvider: ThreeDSProvider? = nil
    ) -> PaymentSheetViewModel {
        PaymentSheetViewModel(
            checkout: checkout,
            cardTokenizer: cardTokenizer,
            walletTokenizer: walletTokenizer,
            threeDSProvider: threeDSProvider,
            applePayMerchantIdentifier: TestJSON.applePayMerchantId,
            onEvent: { [unowned self] event in
                if case let .error(code, message) = event { errors.append((code, message)) }
            },
            onResult: { _ in }
        )
    }

    // MARK: - Buyer message

    func testCodeWithPresetShowsThePresetNotTheAPIText() async {
        let declined = PaypercutError.api(code: "card_declined", serverMessage: "Do not honour (05)", httpStatus: 402)
        let vm = makeViewModel(makeCheckout(), cardTokenizer: FakeCardTokenizer(error: declined))
        await vm.load()
        await vm.payWithCard(email: nil)

        XCTAssertEqual(vm.inlineError, "Your card was declined. Please try again.")
    }

    func testUnknownAPIErrorShowsGenericMessageWithCodeAndRequestId() async {
        StubURLProtocol.responseHeaders = ["x-request-id": "req_123"]
        let checkout = makeCheckout(["/v1/payment_methods": (400, Data(#"{"code":"invalid_request","message":"Invalid card[token]: not authenticated"}"#.utf8))])
        let vm = makeViewModel(checkout)
        await vm.load()
        await vm.payWithCard(email: nil)

        let shown = generic + "\nRef: invalid_request · req_123"
        XCTAssertEqual(vm.inlineError, shown)
        XCTAssertEqual(errors.last?.code, "invalid_request")
        XCTAssertEqual(errors.last?.message, shown)
        XCTAssertEqual(checkout.lastError, PaypercutErrorDetails(
            code: "invalid_request",
            message: shown,
            detail: "HTTP 400 invalid_request Invalid card[token]: not authenticated",
            requestId: "req_123",
            stage: .paymentMethodCreate
        ))
    }

    func testNetworkFailureShowsNetworkReference() async {
        let offline = PaypercutError.transport(underlying: "The Internet connection appears to be offline.")
        let checkout = makeCheckout()
        let vm = makeViewModel(checkout, cardTokenizer: FakeCardTokenizer(error: offline))
        await vm.load()
        await vm.payWithCard(email: nil)

        XCTAssertEqual(vm.inlineError, generic + "\nRef: tokenization_failed")
        XCTAssertEqual(checkout.lastError?.stage, .tokenization)
        XCTAssertEqual(checkout.lastError?.detail, String(describing: offline))
        XCTAssertEqual(PaymentSheetViewModel.reference(for: offline, requestId: nil), "Ref: network")
    }

    func testAPIErrorWithoutCodeReferencesTheHTTPStatus() {
        let error = PaypercutError.api(code: nil, serverMessage: "Request failed (502).", httpStatus: 502)
        XCTAssertEqual(PaymentSheetViewModel.reference(for: error, requestId: "req_9"), "Ref: http_502 · req_9")
    }

    // MARK: - lastError per stage

    func testSessionLoadFailureIsRecorded() async {
        let checkout = makeCheckout(["/v1/elements/sessions": (500, Data(#"{"code":"api_error","message":"Internal"}"#.utf8))])
        let vm = makeViewModel(checkout)
        await vm.load()

        guard case let .result(.failed(message)) = vm.state else { return XCTFail("expected .failed, got \(vm.state)") }
        XCTAssertEqual(message, generic + "\nRef: api_error")
        XCTAssertEqual(checkout.lastError?.stage, .sessionLoad)
    }

    func testThreeDSFailureShowsPresetAndKeepsTheReasonForTheIntegrator() async {
        let checkout = makeCheckout()
        let vm = makeViewModel(checkout, threeDSProvider: RejectingThreeDSProvider())
        await vm.load()
        await vm.payWithCard(email: nil)

        XCTAssertEqual(vm.inlineError, "Your bank could not verify this card. Please try again or use another card.")
        XCTAssertFalse(vm.inlineError?.contains("3DS rejected") ?? true, "the provider reason is never shown to the buyer")
        XCTAssertEqual(checkout.lastError?.stage, .threeDS)
        XCTAssertEqual(checkout.lastError?.detail, "3DS rejected")
    }

    func testDetailIsTruncated() {
        let details = PaypercutErrorDetails(code: nil, message: "m", detail: String(repeating: "x", count: 5000), requestId: nil, stage: .tokenization)
        XCTAssertEqual(details.detail?.count, PaypercutErrorDetails.maxDetailLength)
    }

    // MARK: - Apple Pay

    func testApplePayTokenizationFailureIsRecordedOnANewConfirmationSession() async throws {
        let checkout = makeCheckout()
        let wallet = FakeWalletTokenizer(error: PaypercutError.api(code: nil, serverMessage: "Apple Pay tokenization failed (422)", httpStatus: 422))
        let vm = makeViewModel(checkout, walletTokenizer: wallet)
        await vm.load()

        let produced = await vm.payWithApplePay(applePaymentData: Data("{}".utf8), email: nil)

        XCTAssertFalse(produced)
        XCTAssertEqual(vm.inlineError, generic + "\nRef: tokenization_failed")
        XCTAssertEqual(checkout.lastError?.stage, .wallet)

        // The report runs off the payment path; wait for it.
        for _ in 0..<50 where eventRequests().isEmpty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let create = try XCTUnwrap(captured.first { $0.url?.path == "/v1/confirmation_sessions" })
        let createBody = try XCTUnwrap(create.httpBodyData.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertEqual(createBody["wallet"] as? String, "apple_pay")
        let event = try XCTUnwrap(eventRequests().first)
        XCTAssertEqual(event.url?.path, "/v1/confirmation_sessions/id_1/events")
    }

    private func eventRequests() -> [URLRequest] {
        captured.filter { $0.url?.path.hasSuffix("/events") == true }
    }

    func testStageRawValuesAreSnakeCase() {
        XCTAssertEqual(PaypercutErrorDetails.Stage.sessionLoad.rawValue, "session_load")
        XCTAssertEqual(PaypercutErrorDetails.Stage.confirmationSession.rawValue, "confirmation_session")
        XCTAssertEqual(PaypercutErrorDetails.Stage.tokenization.rawValue, "tokenization")
        XCTAssertEqual(PaypercutErrorDetails.Stage.wallet.rawValue, "wallet")
        XCTAssertEqual(PaypercutErrorDetails.Stage.threeDS.rawValue, "three_ds")
        XCTAssertEqual(PaypercutErrorDetails.Stage.paymentMethodCreate.rawValue, "payment_method_create")
    }
}
