import XCTest
@_spi(PaypercutInternal) @testable import Paypercut

final class PaypercutEnvironmentTests: XCTestCase {

    private func custom(
        bff: String = "https://buy.custom.paypercut.io",
        api: String = "https://api.custom.paypercut.io"
    ) throws -> PaypercutEnvironment {
        try PaypercutEnvironment.custom(bffBaseURL: bff, apiBaseURL: api)
    }

    private func assertRejected(_ url: String, _ reason: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try custom(bff: url), file: file, line: line) { error in
            XCTAssertEqual(error as? PaypercutEnvironmentError, .invalidBaseURL(name: "bffBaseURL", reason: reason),
                           file: file, line: line)
        }
        XCTAssertThrowsError(try custom(api: url), file: file, line: line) { error in
            XCTAssertEqual(error as? PaypercutEnvironmentError, .invalidBaseURL(name: "apiBaseURL", reason: reason),
                           file: file, line: line)
        }
    }

    func testProdTargetsTheProductionHosts() {
        let env = PaypercutEnvironment.prod
        XCTAssertEqual(env.bffBaseURL.absoluteString, "https://buy.paypercut.io")
        XCTAssertEqual(env.apiBaseURL.absoluteString, "https://api.paypercut.io")
        XCTAssertEqual(env.threeDSAuthenticationURL.absoluteString, "https://buy.paypercut.io/api/3ds/authenticate/mobile")
        XCTAssertEqual(env.threeDSChallengeResultURL.absoluteString, "https://buy.paypercut.io/api/3ds/challenge-result/mobile")
    }

    func testCustomAcceptsPaypercutHostsAndDerivesThe3DSEndpoints() throws {
        let env = try custom()
        XCTAssertEqual(env.bffBaseURL.absoluteString, "https://buy.custom.paypercut.io")
        XCTAssertEqual(env.apiBaseURL.absoluteString, "https://api.custom.paypercut.io")
        XCTAssertEqual(env.threeDSAuthenticationURL.absoluteString, "https://buy.custom.paypercut.io/api/3ds/authenticate/mobile")
        XCTAssertEqual(env.threeDSChallengeResultURL.absoluteString, "https://buy.custom.paypercut.io/api/3ds/challenge-result/mobile")
    }

    func testCustomAcceptsTheApexDomains() throws {
        let env = try custom(bff: "https://paypercut.io", api: "https://paypercut.net")
        XCTAssertEqual(env.bffBaseURL.absoluteString, "https://paypercut.io")
        XCTAssertEqual(env.apiBaseURL.absoluteString, "https://paypercut.net")
    }

    func testCustomNormalisesCaseAndATrailingSlash() throws {
        let env = try custom(bff: "HTTPS://Buy.Custom.Paypercut.IO/", api: "https://api.custom.paypercut.io/")
        XCTAssertEqual(env.bffBaseURL.absoluteString, "https://buy.custom.paypercut.io")
        XCTAssertEqual(env.apiBaseURL.absoluteString, "https://api.custom.paypercut.io")
    }

    func testCustomRejectsHostsOutsidePaypercutDomains() {
        let reason = "must be a paypercut.io or paypercut.net host"
        assertRejected("https://evilpaypercut.net", reason)
        assertRejected("https://paypercut.net.evil.com", reason)
        assertRejected("https://paypercut.com", reason)
        assertRejected("https://example.com", reason)
        assertRejected("https://10.0.2.2", reason)
    }

    func testCustomRejectsNonHTTPSSchemes() {
        assertRejected("http://api.custom.paypercut.io", "must use https")
        assertRejected("ftp://api.custom.paypercut.io", "must use https")
        assertRejected("api.custom.paypercut.io", "must use https")
        assertRejected("", "must use https")
    }

    func testCustomRejectsCredentialsPortsPathsQueriesAndFragments() {
        assertRejected("https://user:pass@api.custom.paypercut.io", "must not contain credentials")
        assertRejected("https://evil.com@api.custom.paypercut.io", "must not contain credentials")
        assertRejected("https://api.custom.paypercut.io:8443", "must not set a port")
        assertRejected("https://api.custom.paypercut.io/v1", "must not have a path")
        assertRejected("https://api.custom.paypercut.io?x=1", "must not have a query or fragment")
        assertRejected("https://api.custom.paypercut.io#x", "must not have a query or fragment")
    }

    func testCustomRejectsMalformedURLs() {
        assertRejected("https://api custom.paypercut.io", "is not a valid URL")
    }

    func testEnvironmentsCompareByTheirURLs() throws {
        XCTAssertEqual(try custom(), try custom())
        XCTAssertNotEqual(PaypercutEnvironment.prod, try custom())
        XCTAssertEqual(PaypercutEnvironment.prod, try custom(bff: "https://buy.paypercut.io", api: "https://api.paypercut.io"))
    }

    func testErrorDescriptionNamesTheURLAndReason() {
        XCTAssertEqual(
            PaypercutEnvironmentError.invalidBaseURL(name: "apiBaseURL", reason: "must use https").description,
            "apiBaseURL must use https"
        )
    }
}
