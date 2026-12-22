import XCTest
@testable import Paypercut

private struct StubEngineError: Error, CustomStringConvertible {
    let description: String
}

private struct FailingThreeDSProvider: ThreeDSProvider {
    let error: Error
    func authenticate(tokenId: String?, tokenIntentId: String?, cardBrand: String?, btPublicKey: String, livemode: Bool, cardholderName: String?, cardholderEmail: String?, threeDSSessionId: String?, requestChallenge: Bool) async throws -> ThreeDSAuthentication {
        throw error
    }
}

final class ThreeDSSessionStartFailureDetailTests: XCTestCase {

    func testDetailKeepsTheEngineError() {
        let failure = ThreeDSSessionStartFailure(underlying: StubEngineError(description: #"invalidInput("Unsupported message version: 2.1.0")"#))
        XCTAssertEqual(failure.detail, #"invalidInput("Unsupported message version: 2.1.0")"#)
    }

    func testUnsupportedMessageVersionIsRecognised() {
        let failure = ThreeDSSessionStartFailure(underlying: StubEngineError(description: #"invalidInput("Unsupported message version: 2.1.0")"#))
        XCTAssertEqual(failure.unsupportedMessageVersion, "2.1.0")
    }

    func testOtherFailuresHaveNoUnsupportedVersion() {
        XCTAssertNil(ThreeDSSessionStartFailure(underlying: StubEngineError(description: "sessionCreationError(timeout)")).unsupportedMessageVersion)
        XCTAssertNil(ThreeDSSessionStartFailure(underlying: StubEngineError(description: "invalidInput(\"Bad directory server 2.2.0\")")).unsupportedMessageVersion)
    }

    func testDetailIsBounded() {
        let failure = ThreeDSSessionStartFailure(underlying: StubEngineError(description: String(repeating: "x", count: 500)))
        XCTAssertEqual(failure.detail.count, ThreeDSSessionStartFailure.maxDetailLength)
    }
}

@MainActor
final class ThreeDSSessionStartFailureFlowTests: XCTestCase {
    private var captured: [URLRequest] = []
    private var errors: [(code: String?, message: String)] = []
    private var checkout: Paypercut?

    override func tearDown() {
        StubURLProtocol.handler = nil
        captured = []
        errors = []
        checkout = nil
        super.tearDown()
    }

    private func payWithCard(engineError: String, proceedOnThreeDSUnavailable: Bool = false) async -> PaymentSheetViewModel {
        let config = PaypercutConfig(publishableKey: "pk_test_1", amount: 4200, currency: "EUR", environment: .customHosts, proceedOnThreeDSUnavailable: proceedOnThreeDSUnavailable)
        let checkout = StubURLProtocol.makeCheckout(config: config) { [unowned self] request in
            captured.append(request)
            switch request.url?.path ?? "" {
            case "/v1/elements/sessions": return (200, TestJSON.elements)
            case "/v1/three_d_secure_sessions": return (200, Data(#"{"id":"tds_1"}"#.utf8))
            case "/v1/payment_methods": return (201, TestJSON.paymentMethod(id: "pm_1"))
            default: return (200, TestJSON.confirmationSession)
            }
        }
        self.checkout = checkout
        let failure = ThreeDSSessionStartFailure(underlying: StubEngineError(description: engineError))
        let vm = PaymentSheetViewModel(
            checkout: checkout,
            cardTokenizer: FakeCardTokenizer(),
            walletTokenizer: FakeWalletTokenizer(),
            threeDSProvider: FailingThreeDSProvider(error: failure),
            onEvent: { [unowned self] event in
                if case let .error(code, message) = event { errors.append((code, message)) }
            },
            onResult: { _ in }
        )
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")
        return vm
    }

    private func failedEventData() throws -> [String: Any] {
        let request = try XCTUnwrap(captured.first { $0.url?.path == "/v1/three_d_secure_sessions/tds_1/events" })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBodyData)) as? [String: Any])
        XCTAssertEqual(json["type"] as? String, "three_d_secure_session.failed")
        XCTAssertEqual(json["key"] as? String, "pk_test_1")
        return try XCTUnwrap(json["data"] as? [String: Any])
    }

    func testUnsupportedVersionIsReportedAndStopsThePayment() async throws {
        let vm = await payWithCard(engineError: #"invalidInput("Unsupported message version: 2.1.0")"#)

        let data = try failedEventData()
        XCTAssertEqual(data["reason"] as? String, "elements_three_ds_provider_session_failed")
        XCTAssertEqual(data["provider_error_code"] as? String, #"invalidInput("Unsupported message version: 2.1.0")"#)
        XCTAssertNotNil(data["message"] as? String)

        let expected = Localization.string("ppc.error.threedsVersionUnsupported", locale: nil)
        XCTAssertEqual(expected, "This card can't be verified in the app. Please use another card.")
        XCTAssertEqual(vm.inlineError, expected)
        XCTAssertEqual(errors.last?.code, "threeds_unavailable")
        XCTAssertEqual(errors.last?.message, expected)
        XCTAssertFalse(captured.contains { $0.url?.path == "/v1/payment_methods" }, "no payment method without 3-D Secure")
        XCTAssertEqual(checkout?.lastError?.stage, .threeDS)
        XCTAssertEqual(checkout?.lastError?.stage.rawValue, "three_ds")
        XCTAssertEqual(checkout?.lastError?.code, "threeds_unavailable")
        XCTAssertEqual(checkout?.lastError?.message, expected)
        XCTAssertTrue(checkout?.lastError?.detail?.contains("version 2.1.0") ?? false, checkout?.lastError?.detail ?? "nil")
    }

    func testUnsupportedVersionProceedsWithoutThreeDSWhenAllowed() async throws {
        let vm = await payWithCard(engineError: #"invalidInput("Unsupported message version: 2.1.0")"#, proceedOnThreeDSUnavailable: true)

        let data = try failedEventData()
        XCTAssertEqual(data["provider_error_code"] as? String, #"invalidInput("Unsupported message version: 2.1.0")"#)
        XCTAssertNil(vm.inlineError)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertTrue(captured.contains { $0.url?.path == "/v1/payment_methods" }, "the payment method is created without 3-D Secure")
    }

    func testOtherSessionFailuresUseTheSameReasonWithTheirOwnDetail() async throws {
        let vm = await payWithCard(engineError: "sessionCreationError(timeout)", proceedOnThreeDSUnavailable: true)

        let data = try failedEventData()
        XCTAssertEqual(data["reason"] as? String, "elements_three_ds_provider_session_failed")
        XCTAssertEqual(data["provider_error_code"] as? String, "sessionCreationError(timeout)")
        XCTAssertEqual(errors.last?.code, "threeds_unavailable")
        XCTAssertEqual(vm.inlineError, Localization.string("ppc.error.threeds", locale: nil), "other start failures keep the general message")
        XCTAssertEqual(checkout?.lastError?.detail, "sessionCreationError(timeout)")
        XCTAssertFalse(captured.contains { $0.url?.path == "/v1/payment_methods" }, "only an unsupported version proceeds")
    }
}
