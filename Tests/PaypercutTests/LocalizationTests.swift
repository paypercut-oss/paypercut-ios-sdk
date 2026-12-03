import XCTest
@testable import Paypercut

final class LocalizationTests: XCTestCase {

    func testExplicitLocaleReturnsVettedTranslation() {
        XCTAssertEqual(Localization.string("ppc.pay", locale: "pl"), "Zapłać")
    }

    func testFullBcp47TagFallsBackToLanguageSubtag() {
        // No "pl-PL.lproj" exists — the resolver should fall back to the "pl" bundle.
        XCTAssertEqual(Localization.string("ppc.pay", locale: "pl-PL"), "Zapłać")
    }

    func testKeyMissingInLocaleFallsBackToEnglish() {
        // cardDeclined has no vetted translation, so it is omitted from pl.lproj → English base.
        XCTAssertEqual(
            Localization.string("ppc.error.cardDeclined", locale: "pl"),
            "Your card was declined. Please try again."
        )
    }

    func testNilLocaleResolvesToBaseString() {
        XCTAssertEqual(Localization.string("ppc.pay", locale: nil), "Pay")
    }

    func testUnknownLocaleFallsBackToBase() {
        XCTAssertEqual(Localization.string("ppc.pay", locale: "zz"), "Pay")
    }

    func testUnknownKeyReturnsKey() {
        XCTAssertEqual(Localization.string("ppc.does.not.exist", locale: "pl"), "ppc.does.not.exist")
    }

    func testEveryLocaleTranslatesTheBillingForm() {
        let keys = ["ppc.billingHeader", "ppc.billingCountry", "ppc.billingLine1", "ppc.billingLine2",
                    "ppc.billingCity", "ppc.billingPostalCode", "ppc.billingFieldRequired", "ppc.billingIncomplete"]
        let locales = ["bg", "cs", "da", "de", "el", "es", "fi", "fr", "hu", "it", "nb", "nl", "pl", "pt", "ro", "sk", "sv"]
        for locale in locales {
            for key in keys {
                let english = Localization.string(key, locale: nil)
                XCTAssertNotEqual(Localization.string(key, locale: locale), english, "\(locale) has no translation for \(key)")
            }
        }
    }

    func testBillingStringsAreTranslated() {
        XCTAssertEqual(Localization.string("ppc.billingFieldRequired", locale: "de"), "Erforderlich")
        XCTAssertEqual(Localization.string("ppc.billingIncomplete", locale: "pl"), "Uzupełnij adres rozliczeniowy")
    }
}
