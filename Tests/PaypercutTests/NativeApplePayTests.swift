import XCTest
@testable import Paypercut

/// Apple Pay in the native sheet comes from the `mobile_app_id` elements session, not the payment
/// domain the card session resolves.
@MainActor
final class NativeApplePayTests: XCTestCase {
    private var captured: [URLRequest] = []

    override func tearDown() {
        StubURLProtocol.handler = nil
        captured = []
        super.tearDown()
    }

    // MARK: - Decoding and gating

    private func decode(_ data: Data) throws -> ElementsSession {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(ElementsSession.self, from: data)
    }

    func testDecodesTopLevelApplePayWallet() throws {
        let session = try decode(TestJSON.nativeElements())
        XCTAssertNil(session.paymentDomain)
        XCTAssertEqual(session.wallets?.applePay?.status, "active")
        XCTAssertEqual(session.wallets?.applePay?.merchantRef, TestJSON.applePayMerchantId)
        XCTAssertEqual(session.wallets?.applePay?.tokenization?.registrationId, "reg_1")
        XCTAssertEqual(session.wallets?.applePay?.tokenization?.publicKey, "key_native_bt")
        XCTAssertEqual(
            session.nativeApplePay(for: TestJSON.applePayMerchantId),
            ElementsSession.NativeApplePay(merchantIdentifier: TestJSON.applePayMerchantId, registrationId: "reg_1", publicKey: "key_native_bt")
        )
    }

    func testInactiveWalletIsNotOffered() throws {
        XCTAssertNil(try decode(TestJSON.nativeElements(status: "inactive")).nativeApplePay(for: TestJSON.applePayMerchantId))
    }

    func testWalletForAnotherIdentifierIsNotOffered() throws {
        XCTAssertNil(try decode(TestJSON.nativeElements(merchantRef: "merchant.other")).nativeApplePay(for: TestJSON.applePayMerchantId))
    }

    func testWalletWithoutMerchantRefIsOffered() throws {
        XCTAssertNotNil(try decode(TestJSON.nativeElements(merchantRef: nil)).nativeApplePay(for: TestJSON.applePayMerchantId))
    }

    func testIncompleteTokenizationIsNotOffered() throws {
        for (registrationId, publicKey) in [(nil, "key"), ("reg", nil), ("", "key"), ("reg", "")] as [(String?, String?)] {
            let session = try decode(TestJSON.nativeElements(registrationId: registrationId, publicKey: publicKey))
            XCTAssertNil(session.nativeApplePay(for: TestJSON.applePayMerchantId), "\(String(describing: registrationId)) / \(String(describing: publicKey))")
        }
    }

    func testPaymentDomainWalletAloneIsNotOffered() throws {
        // `TestJSON.elements` carries an active domain Apple Pay wallet and no top-level wallets.
        XCTAssertNil(try decode(TestJSON.elements).nativeApplePay(for: "merchant.paypercut"))
    }

    // MARK: - Requests

    private func query(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    private func makeViewModel(
        identifier: String? = TestJSON.applePayMerchantId,
        account: String? = nil,
        walletTokenizer: WalletTokenizer? = FakeWalletTokenizer(),
        native: @escaping () -> (Int, Data) = { (200, TestJSON.nativeElements()) }
    ) -> PaymentSheetViewModel {
        let config = PaypercutConfig(
            publishableKey: "pk_test_1", account: account, amount: 4200, currency: "EUR",
            environment: .customHosts
        )
        let accountField = account.map { #""account_id": "\#($0)", "# } ?? ""
        let elements = Data("""
        { \(accountField)"payment_domain": { "wallet_provider": { "tenant_id": "ten_1", "public_key": "key_domain_bt" } } }
        """.utf8)
        let checkout = StubURLProtocol.makeCheckout(config: config) { [unowned self] request in
            captured.append(request)
            if request.isNativeElementsSession { return native() }
            switch request.url?.path ?? "" {
            case "/v1/elements/sessions": return (200, elements)
            case "/v1/payment_methods": return (201, TestJSON.paymentMethod(id: "pm_ap"))
            default: return (200, TestJSON.confirmationSession)
            }
        }
        return PaymentSheetViewModel(
            checkout: checkout,
            cardTokenizer: FakeCardTokenizer(),
            walletTokenizer: walletTokenizer,
            applePayMerchantIdentifier: identifier,
            onEvent: { _ in },
            onResult: { _ in }
        )
    }

    private var elementsRequests: [URLRequest] { captured.filter { $0.url?.path == "/v1/elements/sessions" } }

    func testNativeSessionSendsMobileAppIdWithoutBrowserParameters() async throws {
        let vm = makeViewModel()
        await vm.load()

        let native = try XCTUnwrap(elementsRequests.first { $0.isNativeElementsSession })
        let params = query(native)
        XCTAssertEqual(params["mobile_app_id"], TestJSON.applePayMerchantId)
        XCTAssertEqual(params["key"], "pk_test_1")
        XCTAssertEqual(params["type"], "deferred_intent")
        XCTAssertEqual(params["deferred_intent[mode]"], "payment")
        XCTAssertEqual(params["deferred_intent[amount]"], "4200")
        for browserParameter in ["referrer_host", "parent_origin", "elements_group_id", "elements_init_source"] {
            XCTAssertNil(params[browserParameter], browserParameter)
        }
    }

    func testCardSessionStillSendsReferrerHostWithoutMobileAppId() async throws {
        let vm = makeViewModel()
        await vm.load()

        let card = try XCTUnwrap(elementsRequests.first { !$0.isNativeElementsSession })
        let params = query(card)
        XCTAssertEqual(params["referrer_host"], "buy.custom.paypercut.io")
        XCTAssertNil(params["mobile_app_id"])
    }

    func testNoIdentifierSkipsNativeSessionAndHidesApplePay() async {
        let vm = makeViewModel(identifier: nil)
        await vm.load()
        XCTAssertEqual(elementsRequests.count, 1)
        XCTAssertFalse(elementsRequests.contains { $0.isNativeElementsSession })
        XCTAssertFalse(vm.applePayConfigured)
    }

    func testEmptyIdentifierSkipsNativeSession() async {
        let vm = makeViewModel(identifier: "")
        await vm.load()
        XCTAssertFalse(elementsRequests.contains { $0.isNativeElementsSession })
        XCTAssertFalse(vm.applePayConfigured)
    }

    func testNoWalletTokenizerSkipsNativeSession() async {
        let vm = makeViewModel(walletTokenizer: nil)
        await vm.load()
        XCTAssertFalse(elementsRequests.contains { $0.isNativeElementsSession })
        XCTAssertFalse(vm.applePayConfigured)
    }

    // MARK: - Availability

    func testActiveNativeWalletOffersApplePay() async {
        let vm = makeViewModel()
        await vm.load()
        guard case .ready = vm.state else { return XCTFail("expected .ready, got \(vm.state)") }
        XCTAssertTrue(vm.applePayConfigured)
    }

    func testInactiveNativeWalletHidesApplePayButSheetLoads() async {
        let vm = makeViewModel(native: { (200, TestJSON.nativeElements(status: "inactive")) })
        await vm.load()
        guard case .ready = vm.state else { return XCTFail("expected .ready, got \(vm.state)") }
        XCTAssertFalse(vm.applePayConfigured)
    }

    func testNativeSessionErrorHidesApplePayButSheetLoads() async {
        let vm = makeViewModel(native: { (400, Data(#"{"code":"parameter_invalid","message":"bad"}"#.utf8)) })
        await vm.load()
        guard case .ready = vm.state else { return XCTFail("expected .ready, got \(vm.state)") }
        XCTAssertFalse(vm.applePayConfigured)
    }

    func testUnreadableNativeSessionHidesApplePayButSheetLoads() async {
        let vm = makeViewModel(native: { (200, Data("not json".utf8)) })
        await vm.load()
        guard case .ready = vm.state else { return XCTFail("expected .ready, got \(vm.state)") }
        XCTAssertFalse(vm.applePayConfigured)
    }

    func testNativeSessionForAnotherAccountHidesApplePay() async {
        let vm = makeViewModel(account: "acc_1", native: { (200, TestJSON.nativeElements(accountId: "acc_other")) })
        await vm.load()
        guard case .ready = vm.state else { return XCTFail("expected .ready, got \(vm.state)") }
        XCTAssertFalse(vm.applePayConfigured)
    }

    func testNativeSessionForTheConnectedAccountOffersApplePay() async {
        let vm = makeViewModel(account: "acc_1", native: { (200, TestJSON.nativeElements(accountId: "acc_1")) })
        await vm.load()
        XCTAssertTrue(vm.applePayConfigured)
        XCTAssertEqual(
            elementsRequests.first { $0.isNativeElementsSession }?.value(forHTTPHeaderField: "Paypercut-Account"),
            "acc_1"
        )
    }

    func testReloadClearsAPreviouslyActiveWallet() async {
        var active = true
        let vm = makeViewModel(native: { (200, TestJSON.nativeElements(status: active ? "active" : "inactive")) })
        await vm.load()
        XCTAssertTrue(vm.applePayConfigured)
        active = false
        await vm.load()
        XCTAssertFalse(vm.applePayConfigured)
    }

    // MARK: - Tokenization

    func testApplePayTokenizesWithTheNativeRegistration() async throws {
        let tokenizer = FakeWalletTokenizer()
        let vm = makeViewModel(walletTokenizer: tokenizer)
        await vm.load()
        let succeeded = await vm.payWithApplePay(applePaymentData: Data("{}".utf8), email: nil)

        XCTAssertTrue(succeeded)
        let call = try XCTUnwrap(tokenizer.calls.values.first)
        XCTAssertEqual(call.btPublicKey, "key_native_bt")
        XCTAssertEqual(call.merchantRegistrationId, "reg_1")
        XCTAssertFalse(call.livemode)
    }

    func testApplePayDoesNothingWhenNotConfigured() async {
        let tokenizer = FakeWalletTokenizer()
        let vm = makeViewModel(walletTokenizer: tokenizer, native: { (200, TestJSON.nativeElements(status: "inactive")) })
        await vm.load()
        let succeeded = await vm.payWithApplePay(applePaymentData: Data("{}".utf8), email: nil)

        XCTAssertFalse(succeeded)
        XCTAssertTrue(tokenizer.calls.values.isEmpty)
    }
}
