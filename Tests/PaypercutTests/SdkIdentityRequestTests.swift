import XCTest
@testable import Paypercut

@MainActor
final class SdkIdentityRequestTests: XCTestCase {
    private var captured: [URLRequest] = []

    override func tearDown() {
        StubURLProtocol.handler = nil
        captured = []
        super.tearDown()
    }

    private func loadAndPayWithCard() async {
        let config = PaypercutConfig(publishableKey: "pk_test_1", amount: 4200, currency: "EUR", environment: .customHosts)
        let checkout = StubURLProtocol.makeCheckout(config: config) { [unowned self] request in
            captured.append(request)
            switch request.url?.path ?? "" {
            case "/v1/elements/sessions": return (200, TestJSON.elements)
            case "/v1/payment_methods": return (201, TestJSON.paymentMethod(id: "pm_1"))
            default: return (200, Data(#"{"id":"id_1"}"#.utf8))
            }
        }
        let vm = PaymentSheetViewModel(
            checkout: checkout,
            cardTokenizer: FakeCardTokenizer(),
            walletTokenizer: FakeWalletTokenizer(),
            onEvent: { _ in },
            onResult: { _ in }
        )
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")
    }

    func testElementsSessionRequestIdentifiesTheSDK() async throws {
        await loadAndPayWithCard()
        let request = try XCTUnwrap(captured.first { $0.url?.path == "/v1/elements/sessions" })
        let items = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first { $0.name == "_sdk_version" }?.value, "paypercut-ios/\(PaypercutSDK.version)")
    }

    func testConfirmationSessionCarriesSDKMetadata() async throws {
        await loadAndPayWithCard()
        let request = try XCTUnwrap(captured.first { $0.url?.path == "/v1/confirmation_sessions" && $0.httpMethod == "POST" })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBodyData)) as? [String: Any])
        XCTAssertEqual(json["metadata"] as? [String: String], ["sdk_platform": "ios", "sdk_version": PaypercutSDK.version])
    }

    func testIdentityFitsTheServerLimits() {
        XCTAssertEqual(PaypercutSDK.clientVersion, "paypercut-ios/\(PaypercutSDK.version)")
        XCTAssertLessThanOrEqual(PaypercutSDK.clientVersion.count, 64)
        for (key, value) in PaypercutSDK.metadata {
            XCTAssertNotNil(key.range(of: "^[a-zA-Z0-9_-]{1,40}$", options: .regularExpression), key)
            XCTAssertLessThanOrEqual(value.count, 500, key)
        }
    }
}
