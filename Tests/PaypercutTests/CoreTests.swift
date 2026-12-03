import XCTest
@testable import Paypercut

final class CoreTests: XCTestCase {

    func testConfigDefaults() {
        let config = PaypercutConfig(publishableKey: "pk_test_1", amount: 4200, currency: "PLN")
        XCTAssertEqual(config.environment, .prod)
        XCTAssertFalse(config.enableLogging)
        XCTAssertNil(config.locale)
        XCTAssertEqual(config.mode, .payment)
        XCTAssertEqual(config.paymentMethodTypes, ["card"])
    }

    func testCheckoutSessionDecodesSnakeCase() throws {
        let json = Data("""
        {
          "id": "cs_1",
          "amount_total": 4200,
          "currency": { "iso": "PLN", "scale": 2 },
          "payment_method_types": ["card", "blik"],
          "status": "open",
          "mode": "payment",
          "customer": {
            "id": "cus_1",
            "payment_methods": [
              { "id": "pm_1", "type": "card", "card": { "brand": "visa", "last4": "4242", "exp_month": 12, "exp_year": 2030 } }
            ]
          }
        }
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let session = try decoder.decode(CheckoutSession.self, from: json)

        XCTAssertEqual(session.amountTotal, 4200)
        XCTAssertEqual(session.currency.iso, "PLN")
        XCTAssertTrue(session.enables("blik"))
        XCTAssertFalse(session.enables("google_pay"))
        XCTAssertEqual(session.customer?.paymentMethods?.first?.card?.last4, "4242")
    }

    func testCreatePaymentMethodRequestOmitsNilAndKeepsType() throws {
        let request = CreatePaymentMethodRequest(
            type: "card",
            card: .init(
                brand: "visa", last4: "4242", iin: nil, fingerprint: nil, network: nil,
                funding: nil, issuer: nil, country: nil, segment: nil,
                expMonth: 12, expYear: 2030, wallet: nil
            ),
            billingDetails: .init(email: "buyer@example.com", name: nil),
            confirmationToken: .init(tokenIntentId: "ti_1", tokenId: nil)
        )
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let object = try JSONSerialization.jsonObject(with: encoder.encode(request)) as! [String: Any]

        XCTAssertEqual(object["type"] as? String, "card")
        let confirmation = object["confirmation_token"] as! [String: Any]
        XCTAssertEqual(confirmation["token_intent_id"] as? String, "ti_1")
        XCTAssertNil(confirmation["token_id"])
        let card = object["card"] as! [String: Any]
        XCTAssertNil(card["wallet"])
        XCTAssertEqual(card["exp_month"] as? Int, 12)
    }

    func testApiErrorDisplayMessagePassesThroughServerMessage() {
        let apiError = PaypercutError.api(code: "card_declined", serverMessage: "Your card was declined.", httpStatus: 402)
        XCTAssertEqual(apiError.displayMessage, "Your card was declined.")
        let transport = PaypercutError.transport(underlying: "timeout")
        XCTAssertEqual(transport.displayMessage, "Something went wrong. Please try again.")
    }
}
