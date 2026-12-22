import XCTest
@testable import Paypercut

@MainActor
final class ConfirmationSessionFailureTests: XCTestCase {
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

    private func makeViewModel(confirmationSessionStatus: Int, confirmationSessionBody: String) -> PaymentSheetViewModel {
        let config = PaypercutConfig(publishableKey: "pk_test_1", amount: 4200, currency: "EUR", customer: "cus_live_1", environment: .customHosts)
        let checkout = StubURLProtocol.makeCheckout(config: config) { [unowned self] request in
            captured.append(request)
            switch request.url?.path ?? "" {
            case "/v1/elements/sessions": return (200, TestJSON.elements)
            case "/v1/confirmation_sessions": return (confirmationSessionStatus, Data(confirmationSessionBody.utf8))
            case "/v1/payment_methods": return (201, TestJSON.paymentMethod(id: "pm_1"))
            default: return (200, Data(#"{"id":"id_1"}"#.utf8))
            }
        }
        self.checkout = checkout
        return PaymentSheetViewModel(
            checkout: checkout,
            cardTokenizer: FakeCardTokenizer(),
            walletTokenizer: FakeWalletTokenizer(),
            onEvent: { [unowned self] event in
                if case let .error(code, message) = event { errors.append((code, message)) }
            },
            onResult: { _ in }
        )
    }

    private func paymentMethodRequests() -> [URLRequest] {
        captured.filter { $0.url?.path == "/v1/payment_methods" && $0.httpMethod == "POST" }
    }

    func testFailedConfirmationSessionStopsWithTheAPIError() async {
        let vm = makeViewModel(
            confirmationSessionStatus: 404,
            confirmationSessionBody: #"{"code":"resource_missing","message":"No such customer: 'cus_live_1'"}"#
        )
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")

        let shown = "Something went wrong. Please try again.\nRef: resource_missing"
        XCTAssertEqual(vm.inlineError, shown, "the API text is not shown to the buyer")
        XCTAssertEqual(errors.last?.code, "resource_missing")
        XCTAssertEqual(errors.last?.message, shown)
        XCTAssertEqual(checkout?.lastError?.stage, .confirmationSession)
        XCTAssertEqual(checkout?.lastError?.detail, "HTTP 404 resource_missing No such customer: 'cus_live_1'")
        XCTAssertTrue(paymentMethodRequests().isEmpty, "no payment method is created without a confirmation session")
        XCTAssertNil(checkout?.lastConfirmationSessionId)
    }

    func testCreatedConfirmationSessionStillProducesThePaymentMethod() async {
        let vm = makeViewModel(confirmationSessionStatus: 200, confirmationSessionBody: #"{"id":"cs_1"}"#)
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")

        XCTAssertNil(vm.inlineError)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertEqual(paymentMethodRequests().count, 1)
    }
}
