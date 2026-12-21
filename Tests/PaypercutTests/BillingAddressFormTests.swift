import XCTest
@testable import Paypercut

final class BillingAddressFormTests: XCTestCase {
    private typealias Field = BillingAddressForm.Field

    private let complete = BillingAddress(line1: "1 Vitosha Blvd", city: "Sofia", postalCode: "1000", country: "BG")

    private func errors(_ form: BillingAddressForm) -> Set<Field> {
        Set(Field.allCases.filter(form.showsError))
    }

    // MARK: - Prefill

    func testIncompletePrefillStartsExpandedAndFlagsMissingFields() {
        let form = BillingAddressForm(prefill: BillingAddress(city: "Sofia", postalCode: "1000"))
        XCTAssertTrue(form.startsExpanded)
        XCTAssertFalse(form.isComplete)
        XCTAssertEqual(errors(form), [.country, .line1])
        XCTAssertTrue(form.showsIncompleteHint)
    }

    func testWhitespaceOnlyPrefillFieldCountsAsMissing() {
        let form = BillingAddressForm(prefill: BillingAddress(line1: "  ", city: "Sofia", postalCode: "1000", country: "BG"))
        XCTAssertTrue(form.startsExpanded)
        XCTAssertEqual(errors(form), [.line1])
    }

    func testCompletePrefillStartsCollapsedWithoutErrors() {
        let form = BillingAddressForm(prefill: complete)
        XCTAssertFalse(form.startsExpanded)
        XCTAssertTrue(form.isComplete)
        XCTAssertTrue(errors(form).isEmpty)
        XCTAssertFalse(form.showsIncompleteHint)
    }

    func testCompletePrefillWithoutOptionalLine2StillCollapses() {
        XCTAssertNil(complete.line2)
        XCTAssertFalse(BillingAddressForm(prefill: complete).startsExpanded)
    }

    func testFillingFlaggedFieldsClearsErrorsAndHint() {
        var form = BillingAddressForm(prefill: BillingAddress(city: "Sofia", postalCode: "1000"))
        form.line1 = "1 Vitosha Blvd"
        XCTAssertEqual(errors(form), [.country])
        XCTAssertTrue(form.showsIncompleteHint)
        form.country = "BG"
        XCTAssertTrue(errors(form).isEmpty)
        XCTAssertTrue(form.isComplete)
        XCTAssertFalse(form.showsIncompleteHint)
    }

    // MARK: - Fresh form

    func testFreshEmptyFormShowsNoErrors() {
        for prefill in [nil, BillingAddress()] as [BillingAddress?] {
            let form = BillingAddressForm(prefill: prefill)
            XCTAssertTrue(form.startsExpanded)
            XCTAssertFalse(form.isComplete)
            XCTAssertTrue(errors(form).isEmpty)
            XCTAssertFalse(form.showsIncompleteHint)
        }
    }

    func testLeavingAnEmptyFieldFlagsItAndTheCountryBeforeIt() {
        var form = BillingAddressForm(prefill: nil)
        form.leave(.line1)
        XCTAssertEqual(errors(form), [.line1, .country])
        XCTAssertTrue(form.showsIncompleteHint)
    }

    func testLeavingAFilledFieldShowsNoErrorForIt() {
        var form = BillingAddressForm(prefill: nil)
        form.country = "BG"
        form.city = "Sofia"
        form.leave(.city)
        XCTAssertTrue(errors(form).isEmpty)
        XCTAssertFalse(form.showsIncompleteHint)
    }

    func testOptionalLine2NeverShowsAnError() {
        var form = BillingAddressForm(prefill: BillingAddress(city: "Sofia"))
        form.leave(.line2)
        XCTAssertFalse(form.showsError(.line2))
    }

    // MARK: - Completeness (gates Pay)

    func testCompletenessRequiresCountryLine1CityAndPostalCode() {
        for field in Field.required {
            var form = BillingAddressForm(prefill: complete)
            form[field] = " "
            XCTAssertFalse(form.isComplete, "\(field)")
        }
        var form = BillingAddressForm(prefill: complete)
        form.line2 = ""
        XCTAssertTrue(form.isComplete)
    }

    func testAddressIsTrimmedAndDropsBlankFields() {
        var form = BillingAddressForm(prefill: nil)
        form.line1 = " 1 Vitosha Blvd "
        form.line2 = "  "
        form.city = "Sofia"
        form.postalCode = "1000 "
        form.country = "BG"
        XCTAssertEqual(form.address, BillingAddress(line1: "1 Vitosha Blvd", city: "Sofia", postalCode: "1000", country: "BG"))
    }

    func testRequiredFieldPlaceholdersCarryAnAsterisk() {
        for field in [Field.country, .line1, .city, .postalCode] {
            XCTAssertEqual(field.placeholder("Label"), "Label *", "\(field)")
        }
        XCTAssertEqual(Field.line2.placeholder("Address line 2 (optional)"), "Address line 2 (optional)")
    }
}
