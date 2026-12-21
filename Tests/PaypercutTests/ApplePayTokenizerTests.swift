import XCTest
@testable import Paypercut

final class ApplePayTokenizerTests: XCTestCase {

    private func makeTokenizer(
        now: @escaping () -> Date = Date.init,
        handler: @escaping (URLRequest) -> (Int, Data)
    ) -> BasisTheoryApplePayTokenizer {
        StubURLProtocol.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return BasisTheoryApplePayTokenizer(
            baseURL: URL(string: "https://api.basistheory.test")!,
            session: URLSession(configuration: configuration),
            now: now
        )
    }

    private func sentBody(_ request: URLRequest) -> [String: Any]? {
        request.httpBodyData.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    }

    private let okResponse = Data(#"{ "apple_pay": { "id": "ti_ap_5", "card": { "last4": "4242" } } }"#.utf8)

    func testMapsTokenIntentResponseToApplePayCard() async throws {
        let json = Data("""
        { "apple_pay": { "id": "ti_ap_1", "type": "dpan",
          "card": { "bin": "424242", "last4": "4242", "brand": "visa", "funding": "credit",
                    "expiration_month": 12, "expiration_year": 2030,
                    "issuer": { "name": "Test Bank" }, "issuer_country": { "alpha2": "PL" } } } }
        """.utf8)
        let tokenizer = makeTokenizer { request in
            XCTAssertEqual(request.url?.path, "/apple-pay")
            XCTAssertEqual(request.value(forHTTPHeaderField: "BT-API-KEY"), "key_bt")
            return (200, json)
        }

        let card = try await tokenizer.tokenizeApplePay(applePaymentData: Data("{}".utf8), btPublicKey: "key_bt", merchantRegistrationId: "reg_1", livemode: true)

        XCTAssertEqual(card.wallet, "apple_pay")
        XCTAssertEqual(card.tokenIntentId, "ti_ap_1")
        XCTAssertNil(card.tokenId)
        XCTAssertEqual(card.last4, "4242")
        XCTAssertEqual(card.bin, "424242")
        XCTAssertEqual(card.funding, "credit")
        XCTAssertEqual(card.country, "PL")
        XCTAssertEqual(card.expMonth, 12)
        XCTAssertEqual(card.issuer, "Test Bank")
    }

    func testStringIssuerCountryIsTreatedAsAbsent() async throws {
        let json = Data("""
        { "apple_pay": { "id": "ti_ap_2", "card": { "last4": "1111", "issuer_country": "US" } } }
        """.utf8)
        let tokenizer = makeTokenizer { _ in (200, json) }
        let card = try await tokenizer.tokenizeApplePay(applePaymentData: Data("{}".utf8), btPublicKey: "key_bt", merchantRegistrationId: "reg_1", livemode: true)
        XCTAssertNil(card.country)
        XCTAssertEqual(card.last4, "1111")
    }

    func testSandboxInjectsMockPaymentDataAndVersion() async throws {
        let realToken = Data("""
        { "paymentData": { "version": "EC_v1", "data": "REAL_ENCRYPTED", "signature": "sig" },
          "paymentMethod": { "type": "debit" }, "transactionIdentifier": "abc" }
        """.utf8)
        var sentBody: [String: Any]?
        let tokenizer = makeTokenizer { request in
            let body = (request.httpBodyData).flatMap { try? JSONSerialization.jsonObject(with: $0) }
            sentBody = body as? [String: Any]
            return (200, Data(#"{ "apple_pay": { "id": "ti_ap_3", "card": { "last4": "4242" } } }"#.utf8))
        }

        _ = try await tokenizer.tokenizeApplePay(applePaymentData: realToken, btPublicKey: "key_bt", merchantRegistrationId: "reg_1", livemode: false)

        let apd = sentBody?["apple_payment_data"] as? [String: Any]
        let paymentData = apd?["paymentData"] as? [String: Any]
        XCTAssertEqual(paymentData?["version"] as? String, "BasisTheory")
        let injected = (paymentData?["data"] as? String).flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        XCTAssertEqual(injected?["applicationPrimaryAccountNumber"] as? String, "4242424242424242")
    }

    func testLiveModeLeavesPaymentDataUntouched() async throws {
        let realToken = Data("""
        { "paymentData": { "version": "EC_v1", "data": "REAL_ENCRYPTED" } }
        """.utf8)
        var sentBody: [String: Any]?
        let tokenizer = makeTokenizer { request in
            let body = (request.httpBodyData).flatMap { try? JSONSerialization.jsonObject(with: $0) }
            sentBody = body as? [String: Any]
            return (200, Data(#"{ "apple_pay": { "id": "ti_ap_4", "card": { "last4": "4242" } } }"#.utf8))
        }

        _ = try await tokenizer.tokenizeApplePay(applePaymentData: realToken, btPublicKey: "key_bt", merchantRegistrationId: "reg_1", livemode: true)

        let apd = sentBody?["apple_payment_data"] as? [String: Any]
        let paymentData = apd?["paymentData"] as? [String: Any]
        XCTAssertEqual(paymentData?["version"] as? String, "EC_v1")
        XCTAssertEqual(paymentData?["data"] as? String, "REAL_ENCRYPTED")
    }

    func testExpiresAtIsFortyEightHoursAfterCreation() async throws {
        XCTAssertEqual(BasisTheoryApplePayTokenizer.walletResourceTTL, 48 * 60 * 60)
        let created = Date(timeIntervalSince1970: 1_794_085_200) // 2026-11-07T21:00:00Z
        var body: [String: Any]?
        let tokenizer = makeTokenizer(now: { created }) { request in
            body = self.sentBody(request)
            return (200, self.okResponse)
        }

        _ = try await tokenizer.tokenizeApplePay(applePaymentData: Data("{}".utf8), btPublicKey: "key_bt", merchantRegistrationId: "reg_1", livemode: true)

        XCTAssertEqual(body?["expires_at"] as? String, "2026-11-09T21:00:00Z")
        XCTAssertNotNil(body?["apple_payment_data"])
    }

    func testExpiresAtIsSentInBothModes() async throws {
        for livemode in [true, false] {
            var body: [String: Any]?
            let tokenizer = makeTokenizer { request in
                body = self.sentBody(request)
                return (200, self.okResponse)
            }
            let before = Date()
            _ = try await tokenizer.tokenizeApplePay(applePaymentData: Data("{}".utf8), btPublicKey: "key_bt", merchantRegistrationId: "reg_1", livemode: livemode)

            let raw = try XCTUnwrap(body?["expires_at"] as? String, "livemode=\(livemode)")
            let expiresAt = try XCTUnwrap(ISO8601DateFormatter().date(from: raw), "not ISO 8601: \(raw)")
            let ahead = expiresAt.timeIntervalSince(before)
            XCTAssertGreaterThan(ahead, BasisTheoryApplePayTokenizer.walletResourceTTL - 60)
            XCTAssertLessThanOrEqual(ahead, BasisTheoryApplePayTokenizer.walletResourceTTL + 1)
        }
    }

    func testLiveModeSendsMerchantRegistrationId() async throws {
        var body: [String: Any]?
        let tokenizer = makeTokenizer { request in
            body = self.sentBody(request)
            return (200, self.okResponse)
        }
        _ = try await tokenizer.tokenizeApplePay(applePaymentData: Data("{}".utf8), btPublicKey: "key_bt", merchantRegistrationId: "reg_live", livemode: true)
        XCTAssertEqual(body?["merchant_registration_id"] as? String, "reg_live")
    }

    func testTestModeOmitsMerchantRegistrationId() async throws {
        var body: [String: Any]?
        let tokenizer = makeTokenizer { request in
            body = self.sentBody(request)
            return (200, self.okResponse)
        }
        _ = try await tokenizer.tokenizeApplePay(applePaymentData: Data("{}".utf8), btPublicKey: "key_bt", merchantRegistrationId: "reg_test", livemode: false)
        XCTAssertNotNil(body)
        XCTAssertNil(body?["merchant_registration_id"], "mock test data is not decrypted by a certificate")
    }

    func testLiveModeOmitsMissingOrEmptyMerchantRegistrationId() async throws {
        for registrationId in [nil, ""] as [String?] {
            var body: [String: Any]?
            let tokenizer = makeTokenizer { request in
                body = self.sentBody(request)
                return (200, self.okResponse)
            }
            _ = try await tokenizer.tokenizeApplePay(applePaymentData: Data("{}".utf8), btPublicKey: "key_bt", merchantRegistrationId: registrationId, livemode: true)
            XCTAssertNotNil(body)
            XCTAssertNil(body?["merchant_registration_id"])
        }
    }

    func testRequestHostFollowsTheTenantMode() async throws {
        for (livemode, host) in [(true, "api.basistheory.com"), (false, "api.test.basistheory.com")] {
            var url: URL?
            StubURLProtocol.handler = { request in
                url = request.url
                return (200, self.okResponse)
            }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubURLProtocol.self]
            let tokenizer = BasisTheoryApplePayTokenizer(session: URLSession(configuration: configuration))
            _ = try await tokenizer.tokenizeApplePay(applePaymentData: Data("{}".utf8), btPublicKey: "key_bt", merchantRegistrationId: "reg_1", livemode: livemode)
            XCTAssertEqual(url?.host, host, "livemode=\(livemode)")
            XCTAssertEqual(url?.path, "/apple-pay")
        }
    }

    func testNon2xxMapsToApiError() async {
        let tokenizer = makeTokenizer { _ in (422, Data("{}".utf8)) }
        do {
            _ = try await tokenizer.tokenizeApplePay(applePaymentData: Data("{}".utf8), btPublicKey: "key_bt", merchantRegistrationId: "reg_1", livemode: true)
            XCTFail("expected an error")
        } catch let error as PaypercutError {
            guard case let .api(_, _, status) = error else { return XCTFail("expected .api") }
            XCTAssertEqual(status, 422)
        } catch {
            XCTFail("expected PaypercutError, got \(error)")
        }
    }
}
