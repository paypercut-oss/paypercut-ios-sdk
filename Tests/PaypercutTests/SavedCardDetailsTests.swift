import XCTest
@testable import Paypercut

final class SavedCardDetailsTests: XCTestCase {
    private let visaElement = CardElementDetails(brand: "visa", bin: "42424242", last4: "4242")
    private let nothingKnown = CardElementDetails(brand: "unknown", bin: nil, last4: nil)

    override func tearDown() {
        StubURLProtocol.handler = nil
        super.tearDown()
    }

    // MARK: - Token path

    func testTokenPathUsesElementDetails() {
        let card = TokenizedCard.fromToken(id: "tok_1", fingerprint: "fp_1", responseData: nil, element: visaElement)
        XCTAssertEqual(card.brand, "visa")
        XCTAssertEqual(card.bin, "42424242")
        XCTAssertEqual(card.last4, "4242")
        XCTAssertEqual(card.tokenId, "tok_1")
        XCTAssertNil(card.tokenIntentId)
    }

    func testTokenResponseDetailsWinOverElement() {
        let response: [String: Any] = ["brand": "mastercard", "last4": "5454", "expiration_month": 12, "expiration_year": "2030"]
        let card = TokenizedCard.fromToken(id: "tok_1", fingerprint: nil, responseData: response, element: visaElement)
        XCTAssertEqual(card.brand, "mastercard")
        XCTAssertEqual(card.last4, "5454")
        XCTAssertEqual(card.bin, "42424242")
        XCTAssertEqual(card.expMonth, 12)
        XCTAssertEqual(card.expYear, 2030)
    }

    func testPlaceholderResponseValuesFallBackToElement() {
        let response: [String: Any] = ["brand": "unknown", "last4": "****", "expiration_month": 0]
        let card = TokenizedCard.fromToken(id: "tok_1", fingerprint: nil, responseData: response, element: visaElement)
        XCTAssertEqual(card.brand, "visa")
        XCTAssertEqual(card.last4, "4242")
        XCTAssertNil(card.expMonth)
    }

    func testTokenPathWithNothingKnownLeavesDetailsNil() {
        let card = TokenizedCard.fromToken(id: "tok_1", fingerprint: nil, responseData: nil, element: nothingKnown)
        XCTAssertNil(card.brand)
        XCTAssertNil(card.bin)
        XCTAssertNil(card.last4)
        XCTAssertNil(card.expMonth)
        XCTAssertNil(card.expYear)
    }

    // MARK: - Placeholders are never kept

    func testInitDropsPlaceholders() {
        for placeholder in ["", "  ", "unknown", "UNKNOWN", "****", "*"] {
            let card = TokenizedCard(brand: placeholder, last4: placeholder, bin: placeholder, funding: placeholder, country: placeholder, tokenIntentId: "ti_1")
            XCTAssertNil(card.brand, placeholder)
            XCTAssertNil(card.last4, placeholder)
            XCTAssertNil(card.bin, placeholder)
            XCTAssertNil(card.funding, placeholder)
            XCTAssertNil(card.country, placeholder)
        }
        for expiry in [0, -1] {
            let card = TokenizedCard(expMonth: expiry, expYear: expiry, tokenId: "tok_1")
            XCTAssertNil(card.expMonth)
            XCTAssertNil(card.expYear)
        }
        let card = TokenizedCard(brand: "visa", last4: "4242", expMonth: 1, expYear: 2030, tokenIntentId: "ti_1")
        XCTAssertEqual(card.brand, "visa")
        XCTAssertEqual(card.expMonth, 1)
    }

    // MARK: - tokenization_succeeded event

    private func sentCardDetails(for card: TokenizedCard) async throws -> [String: Any] {
        var body: Data?
        let checkout = StubURLProtocol.makeCheckout(config: PaypercutConfig(publishableKey: "pk_test_1", amount: 0, currency: "EUR", mode: .setup, environment: .customHosts)) { request in
            body = request.httpBodyData
            return (200, Data())
        }
        try await checkout.confirmationSessionAPI().sendTokenizationSucceeded(confirmationSessionId: "cs_1", tokenized: card)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(body)) as? [String: Any])
        let data = try XCTUnwrap(json["data"] as? [String: Any])
        let paymentMethod = try XCTUnwrap(data["payment_method"] as? [String: Any])
        let cardBlock = try XCTUnwrap(paymentMethod["card"] as? [String: Any])
        return try XCTUnwrap(cardBlock["details"] as? [String: Any])
    }

    func testEventCarriesRealDetailsOnTokenPath() async throws {
        let card = TokenizedCard.fromToken(
            id: "tok_1", fingerprint: "fp_1",
            responseData: ["expiration_month": 7, "expiration_year": 2031], element: visaElement
        )
        let details = try await sentCardDetails(for: card)
        XCTAssertEqual(details["brand"] as? String, "visa")
        XCTAssertEqual(details["last4"] as? String, "4242")
        XCTAssertEqual(details["bin"] as? String, "42424242")
        XCTAssertEqual(details["expMonth"] as? Int, 7)
        XCTAssertEqual(details["expYear"] as? Int, 2031)
        XCTAssertEqual(details["fingerprint"] as? String, "fp_1")
    }

    func testEventOmitsUnknownDetails() async throws {
        let card = TokenizedCard.fromToken(id: "tok_1", fingerprint: nil, responseData: nil, element: nothingKnown)
        let details = try await sentCardDetails(for: card)
        XCTAssertTrue(details.isEmpty, "expected no placeholder details, got \(details)")
    }
}
