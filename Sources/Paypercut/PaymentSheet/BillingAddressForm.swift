import Foundation

/// The card form's editable billing address: its values, which required fields are missing, which of
/// those show an error, and whether the section starts collapsed.
///
/// A missing required field shows an error straight away when the prefill left it out; otherwise only
/// once the buyer has left it empty. A prefill collapses the section only when it is complete.
struct BillingAddressForm: Equatable {
    enum Field: CaseIterable, Hashable {
        case country, line1, line2, city, postalCode

        static let required: [Field] = [.country, .line1, .city, .postalCode]
        var isRequired: Bool { Self.required.contains(self) }

        /// The field's placeholder, with an asterisk when the field is required.
        func placeholder(_ label: String) -> String { isRequired ? "\(label) *" : label }
    }

    var country: String
    var line1: String
    var line2: String
    var city: String
    var postalCode: String
    /// Required fields the prefill left out — flagged from the start.
    let missingFromPrefill: Set<Field>
    /// Fields the buyer has left after interacting with them.
    private(set) var left: Set<Field> = []
    /// Collapsed to a summary only for a complete prefill.
    let startsExpanded: Bool

    init(prefill: BillingAddress?) {
        country = prefill?.country ?? ""
        line1 = prefill?.line1 ?? ""
        line2 = prefill?.line2 ?? ""
        city = prefill?.city ?? ""
        postalCode = prefill?.postalCode ?? ""
        let values: [Field: String] = [.country: country, .line1: line1, .city: city, .postalCode: postalCode]
        let missing = Set(Field.required.filter { Self.trimmed(values[$0] ?? "") == nil })
        let hasPrefill = !(prefill?.isEmpty ?? true)
        missingFromPrefill = hasPrefill ? missing : []
        startsExpanded = !hasPrefill || !missing.isEmpty
    }

    subscript(field: Field) -> String {
        get {
            switch field {
            case .country: return country
            case .line1: return line1
            case .line2: return line2
            case .city: return city
            case .postalCode: return postalCode
            }
        }
        set {
            switch field {
            case .country: country = newValue
            case .line1: line1 = newValue
            case .line2: line2 = newValue
            case .city: city = newValue
            case .postalCode: postalCode = newValue
            }
        }
    }

    func isMissing(_ field: Field) -> Bool {
        field.isRequired && Self.trimmed(self[field]) == nil
    }

    /// All required fields are filled in.
    var isComplete: Bool { !Field.required.contains(where: isMissing) }

    func showsError(_ field: Field) -> Bool {
        isMissing(field) && (missingFromPrefill.contains(field) || left.contains(field))
    }

    /// Show the "complete your billing address" hint.
    var showsIncompleteHint: Bool {
        !isComplete && Field.allCases.contains(where: showsError)
    }

    /// Records that the buyer left `field`. Country comes first in the form, so leaving any later field
    /// also counts as having passed the country.
    mutating func leave(_ field: Field) {
        left.insert(field)
        if field != .country { left.insert(.country) }
    }

    var address: BillingAddress {
        BillingAddress(
            line1: Self.trimmed(line1), line2: Self.trimmed(line2), city: Self.trimmed(city),
            state: nil, postalCode: Self.trimmed(postalCode), country: Self.trimmed(country)
        )
    }

    private static func trimmed(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}
