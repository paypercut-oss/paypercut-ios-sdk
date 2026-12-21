import XCTest
@testable import Paypercut

@MainActor
final class CustomerRequestTests: XCTestCase {
    private var captured: [URLRequest] = []

    override func tearDown() {
        StubURLProtocol.handler = nil
        captured = []
        super.tearDown()
    }

    private func makeCheckout(customer: String?, account: String?) -> Paypercut {
        let config = PaypercutConfig(
            publishableKey: "pk_test_platform", account: account, amount: 4200, currency: "EUR",
            customer: customer, environment: .customHosts
        )
        let accountField = account.map { #""account_id": "\#($0)", "# } ?? ""
        let elements = Data("""
        { \(accountField)"payment_domain": { "wallet_provider": { "tenant_id": "ten_1", "public_key": "key_test_bt" },
          "wallets": { "apple_pay": { "status": "active", "merchant_ref": "merchant.paypercut" } } } }
        """.utf8)
        let nativeElements = TestJSON.nativeElements(accountId: account)
        return StubURLProtocol.makeCheckout(config: config) { [unowned self] request in
            captured.append(request)
            if request.isNativeElementsSession { return (200, nativeElements) }
            switch request.url?.path ?? "" {
            case "/v1/elements/sessions": return (200, elements)
            case "/v1/payment_methods": return (201, TestJSON.paymentMethod(id: "pm_1"))
            default: return (200, Data(#"{"id":"id_1"}"#.utf8))
            }
        }
    }

    private func makeViewModel(_ checkout: Paypercut) -> PaymentSheetViewModel {
        PaymentSheetViewModel(
            checkout: checkout,
            cardTokenizer: FakeCardTokenizer(),
            walletTokenizer: FakeWalletTokenizer(),
            applePayMerchantIdentifier: TestJSON.applePayMerchantId,
            onEvent: { _ in },
            onResult: { _ in }
        )
    }

    private func requests(to path: String) -> [URLRequest] {
        captured.filter { $0.url?.path == path && $0.httpMethod == "POST" }
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBodyData)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func assertCustomer(
        _ expected: String?, account: String?, on path: String, count: Int,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let matching = requests(to: path)
        XCTAssertEqual(matching.count, count, path, file: file, line: line)
        for request in matching {
            let json = try body(request)
            if let expected {
                XCTAssertEqual(json["customer"] as? String, expected, path, file: file, line: line)
            } else {
                XCTAssertFalse(json.keys.contains("customer"), "\(path) must omit customer", file: file, line: line)
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: PaypercutHeaders.account), account, path, file: file, line: line)
        }
    }

    // MARK: - Config

    func testRequestCustomerIsTrimmedAndBlankIsNil() {
        func customer(_ value: String?) -> String? {
            PaypercutConfig(publishableKey: "pk_test_1", amount: 100, currency: "EUR", customer: value).requestCustomer
        }
        XCTAssertEqual(customer("cus_1"), "cus_1")
        XCTAssertEqual(customer("  cus_1\n"), "cus_1")
        XCTAssertNil(customer(nil))
        XCTAssertNil(customer(""))
        XCTAssertNil(customer(" \t\n "))
    }

    // MARK: - POST /v1/payment_methods

    func testCardPaymentMethodSendsCustomerAndAccount() async throws {
        let vm = makeViewModel(makeCheckout(customer: "cus_1", account: "acc_1"))
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")
        try assertCustomer("cus_1", account: "acc_1", on: "/v1/payment_methods", count: 1)
    }

    func testCardPaymentMethodOmitsCustomerWhenNotSet() async throws {
        let vm = makeViewModel(makeCheckout(customer: nil, account: nil))
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")
        try assertCustomer(nil, account: nil, on: "/v1/payment_methods", count: 1)
    }

    func testCardPaymentMethodOmitsBlankCustomer() async throws {
        let vm = makeViewModel(makeCheckout(customer: "   ", account: "acc_1"))
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")
        try assertCustomer(nil, account: "acc_1", on: "/v1/payment_methods", count: 1)
    }

    func testApplePayPaymentMethodSendsCustomerAndAccount() async throws {
        let vm = makeViewModel(makeCheckout(customer: "cus_1", account: "acc_1"))
        await vm.load()
        XCTAssertTrue(vm.applePayConfigured)
        await vm.payWithApplePay(applePaymentData: Data("{}".utf8), email: nil)
        try assertCustomer("cus_1", account: "acc_1", on: "/v1/payment_methods", count: 1)
    }

    func testApplePayPaymentMethodOmitsCustomerWhenNotSet() async throws {
        let vm = makeViewModel(makeCheckout(customer: nil, account: nil))
        await vm.load()
        await vm.payWithApplePay(applePaymentData: Data("{}".utf8), email: nil)
        try assertCustomer(nil, account: nil, on: "/v1/payment_methods", count: 1)
    }

    // MARK: - POST /v1/confirmation_sessions

    func testConfirmationSessionSendsTrimmedCustomer() async throws {
        let vm = makeViewModel(makeCheckout(customer: "  cus_1\n", account: "acc_1"))
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")
        try assertCustomer("cus_1", account: "acc_1", on: "/v1/confirmation_sessions", count: 1)
    }

    func testConfirmationSessionOmitsBlankCustomer() async throws {
        let vm = makeViewModel(makeCheckout(customer: "   ", account: nil))
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")
        try assertCustomer(nil, account: nil, on: "/v1/confirmation_sessions", count: 1)
    }

    // MARK: - POST /v1/three_d_secure_sessions

    private func createBothThreeDSSessions(customer: String?, account: String?) async throws {
        let api = makeCheckout(customer: customer, account: account).confirmationSessionAPI()
        _ = try await api.createThreeDSSession(confirmationSessionId: "cs_1")
        _ = try await api.createThreeDSSession(paymentIntentId: "pi_1")
    }

    func testThreeDSSessionsSendCustomerAndAccount() async throws {
        try await createBothThreeDSSessions(customer: "cus_1", account: "acc_1")
        try assertCustomer("cus_1", account: "acc_1", on: "/v1/three_d_secure_sessions", count: 2)
        let bodies = try requests(to: "/v1/three_d_secure_sessions").map(body)
        XCTAssertEqual(bodies[0]["confirmation_session"] as? String, "cs_1")
        XCTAssertEqual(bodies[1]["payment_intent"] as? String, "pi_1")
    }

    func testThreeDSSessionsOmitCustomerWhenNotSet() async throws {
        try await createBothThreeDSSessions(customer: nil, account: nil)
        try assertCustomer(nil, account: nil, on: "/v1/three_d_secure_sessions", count: 2)
    }

    func testThreeDSSessionsSendCustomerWithoutAccount() async throws {
        try await createBothThreeDSSessions(customer: "cus_1", account: nil)
        try assertCustomer("cus_1", account: nil, on: "/v1/three_d_secure_sessions", count: 2)
    }
}
