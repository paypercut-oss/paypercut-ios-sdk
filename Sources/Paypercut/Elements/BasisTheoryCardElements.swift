#if canImport(BasisTheoryElements)
import Foundation
import Combine
import BasisTheoryElements
import UIKit

/// Owns the three card input elements and tracks their combined completeness. The SwiftUI card form
/// renders these exact field instances (via `UIViewRepresentable`); the card tokenizer reads them to
/// mint a token intent / token. The PAN lives only inside these fields — never in the SDK, the app,
/// or our servers.
@MainActor
final class BasisTheoryCardElements: ObservableObject {
    let numberField = CardNumberUITextField()
    let expiryField = CardExpirationDateUITextField()
    let cvcField = CardVerificationCodeUITextField()

    /// True once all three fields are individually complete — gates the Pay button.
    @Published private(set) var isComplete = false

    /// Per-field validation flags for inline errors. A field is flagged only once it's been touched
    /// (edited then blurred) and holds non-empty, invalid content — so nothing turns red mid-typing.
    @Published private(set) var numberError = false
    @Published private(set) var expiryError = false
    @Published private(set) var cvcError = false

    private struct FieldState {
        var complete = false
        var valid = true
        var empty = true
        var touched = false

        /// Errored once touched and holding non-empty, invalid content.
        var isErrored: Bool { touched && !empty && !valid }

        mutating func apply(_ event: ElementEvent) {
            complete = event.complete
            valid = event.valid
            empty = event.empty
        }
    }
    private var number = FieldState()
    private var expiry = FieldState()
    private var cvc = FieldState()
    private var cancellables: Set<AnyCancellable> = []

    init() {
        // Associate the CVC with the card number so its length follows the detected brand (3 vs 4).
        cvcField.setConfig(options: CardVerificationCodeOptions(cardNumberUITextField: numberField))
        configureAppearance()

        observe(numberField) { [weak self] in self?.number.apply($0) }
        observe(expiryField) { [weak self] in self?.expiry.apply($0) }
        observe(cvcField) { [weak self] in self?.cvc.apply($0) }

        // Mark a field touched on blur so its error surfaces only after the buyer leaves it.
        numberField.addAction(UIAction { [weak self] _ in self?.number.touched = true; self?.recompute() }, for: .editingDidEnd)
        expiryField.addAction(UIAction { [weak self] _ in self?.expiry.touched = true; self?.recompute() }, for: .editingDidEnd)
        cvcField.addAction(UIAction { [weak self] _ in self?.cvc.touched = true; self?.recompute() }, for: .editingDidEnd)
    }

    /// The `data` dictionary for `createTokenIntent` / `createToken`. The element references are
    /// replaced with their captured values during tokenization; raw values never leave the fields.
    func tokenizationData() -> [String: Any] {
        [
            "number": numberField,
            "expiration_month": expiryField.month(),
            "expiration_year": expiryField.year(),
            "cvc": cvcField,
        ]
    }

    /// Brand, BIN and last 4 as reported by the card number element (BIN and last 4 only once the
    /// number is complete).
    func cardDetails() -> CardElementDetails {
        let metadata = numberField.cardMetadata
        return CardElementDetails(brand: metadata.cardBrand, bin: metadata.cardBin, last4: metadata.cardLast4)
    }

    // Placeholders are not localized yet.
    private func configureAppearance() {
        numberField.placeholder = "Card number"
        numberField.keyboardType = .numberPad
        expiryField.placeholder = "MM/YY"
        expiryField.keyboardType = .numberPad
        cvcField.placeholder = "CVC"
        cvcField.keyboardType = .numberPad
        for field in [numberField, expiryField, cvcField] {
            field.borderStyle = .none
            field.font = .preferredFont(forTextStyle: .body)
        }
    }

    private func observe(_ element: some ElementProtocol, update: @escaping (ElementEvent) -> Void) {
        element.subject
            .receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { _ in }, receiveValue: { [weak self] event in
                update(event)
                self?.recompute()
            })
            .store(in: &cancellables)
    }

    private func recompute() {
        isComplete = number.complete && expiry.complete && cvc.complete
        numberError = number.isErrored
        expiryError = expiry.isErrored
        cvcError = cvc.isErrored
    }
}
#endif
