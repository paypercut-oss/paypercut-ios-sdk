import XCTest
@testable import Paypercut

final class TokenizedCardTests: XCTestCase {

    private func encode(_ request: CreatePaymentMethodRequest) throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try JSONSerialization.jsonObject(with: encoder.encode(request)) as! [String: Any]
    }

    func testManualCardMapsToTokenIntentWithoutWallet() throws {
        let card = TokenizedCard(
            brand: "visa", last4: "4242", bin: "424242",
            funding: "credit", country: "PL", expMonth: 12, expYear: 2030,
            tokenIntentId: "ti_1"
        )
        let object = try encode(card.toCreatePaymentMethodRequest(email: "buyer@example.com"))

        XCTAssertEqual(object["type"] as? String, "card")
        let cardObj = object["card"] as! [String: Any]
        XCTAssertEqual(cardObj["iin"] as? String, "424242")
        XCTAssertNil(cardObj["wallet"])
        let confirmation = object["confirmation_token"] as! [String: Any]
        XCTAssertEqual(confirmation["token_intent_id"] as? String, "ti_1")
        XCTAssertNil(confirmation["token_id"])
        let billing = object["billing_details"] as! [String: Any]
        XCTAssertEqual(billing["email"] as? String, "buyer@example.com")
    }

    func testCardholderNameFlowsToBillingDetails() throws {
        let card = TokenizedCard(brand: "visa", last4: "4242", tokenIntentId: "ti_1")
        let object = try encode(card.toCreatePaymentMethodRequest(email: "buyer@example.com", name: "Jane Roe"))

        let billing = object["billing_details"] as! [String: Any]
        XCTAssertEqual(billing["name"] as? String, "Jane Roe")
        XCTAssertEqual(billing["email"] as? String, "buyer@example.com")
    }

    func testNameOnlyStillEmitsBillingDetails() throws {
        let card = TokenizedCard(last4: "4242", tokenIntentId: "ti_1")
        let object = try encode(card.toCreatePaymentMethodRequest(email: nil, name: "Jane Roe"))

        let billing = object["billing_details"] as! [String: Any]
        XCTAssertEqual(billing["name"] as? String, "Jane Roe")
        XCTAssertNil(billing["email"])
    }

    func testApplePayEmitsWalletBlock() throws {
        let card = TokenizedCard(brand: "mastercard", last4: "1111", wallet: "apple_pay", tokenIntentId: "ti_ap")
        let object = try encode(card.toCreatePaymentMethodRequest(email: nil))

        let cardObj = object["card"] as! [String: Any]
        let wallet = cardObj["wallet"] as! [String: Any]
        XCTAssertEqual(wallet["type"] as? String, "apple_pay")
        XCTAssertNil(object["billing_details"])
    }

    func testSetupPathUsesTokenId() throws {
        let card = TokenizedCard(last4: "0000", tokenId: "tok_1")
        let object = try encode(card.toCreatePaymentMethodRequest(email: nil))
        let confirmation = object["confirmation_token"] as! [String: Any]
        XCTAssertEqual(confirmation["token_id"] as? String, "tok_1")
        XCTAssertNil(confirmation["token_intent_id"])
    }
}
