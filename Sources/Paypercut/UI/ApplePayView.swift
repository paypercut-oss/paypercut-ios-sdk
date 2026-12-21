#if canImport(BasisTheoryElements)
import SwiftUI
import PassKit

/// The native Apple Pay button.
struct ApplePayButton: UIViewRepresentable {
    var type: PKPaymentButtonType = .plain
    var style: PKPaymentButtonStyle = .automatic
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> PKPaymentButton {
        let button = PKPaymentButton(paymentButtonType: type, paymentButtonStyle: style)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        return button
    }

    func updateUIView(_ uiView: PKPaymentButton, context: Context) {
        context.coordinator.action = action
    }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tapped() { action() }
    }
}

/// Presents `PKPaymentAuthorizationController` and, on authorization, hands the encrypted
/// `PKPaymentToken.paymentData` to the view model. Native in-app Apple Pay validates the merchant
/// via the app's entitlement — there is no `onvalidatemerchant` step (that is ApplePayJS-only).
@MainActor
final class ApplePayCoordinator: NSObject, PKPaymentAuthorizationControllerDelegate {
    private var onAuthorize: ((Data, PKContact?) async -> Bool)?
    private var onFinish: (() -> Void)?
    private var controller: PKPaymentAuthorizationController?

    /// Whether the device can present Apple Pay for the given networks at all.
    static func canMakePayments() -> Bool { PKPaymentAuthorizationController.canMakePayments() }

    func present(
        request: PKPaymentRequest,
        onAuthorize: @escaping (Data, PKContact?) async -> Bool,
        onFinish: @escaping () -> Void
    ) {
        self.onAuthorize = onAuthorize
        self.onFinish = onFinish
        let controller = PKPaymentAuthorizationController(paymentRequest: request)
        controller.delegate = self
        self.controller = controller
        controller.present(completion: nil)
    }

    nonisolated func paymentAuthorizationController(
        _ controller: PKPaymentAuthorizationController,
        didAuthorizePayment payment: PKPayment,
        handler completion: @escaping (PKPaymentAuthorizationResult) -> Void
    ) {
        let tokenJSON = Self.serialize(payment.token)
        let billingContact = payment.billingContact
        Task { @MainActor in
            let succeeded = await onAuthorize?(tokenJSON, billingContact) ?? false
            completion(PKPaymentAuthorizationResult(status: succeeded ? .success : .failure, errors: nil))
        }
    }

    /// The full Apple Pay token as JSON (`paymentData` nested + `paymentMethod` + `transactionIdentifier`),
    /// which is the shape the tokenizer expects.
    nonisolated static func serialize(_ token: PKPaymentToken) -> Data {
        let paymentData = (try? JSONSerialization.jsonObject(with: token.paymentData)) ?? [:]
        var method: [String: Any] = ["type": typeString(token.paymentMethod.type)]
        if let displayName = token.paymentMethod.displayName { method["displayName"] = displayName }
        if let network = token.paymentMethod.network?.rawValue { method["network"] = network }
        let full: [String: Any] = [
            "paymentData": paymentData,
            "paymentMethod": method,
            "transactionIdentifier": token.transactionIdentifier,
        ]
        return (try? JSONSerialization.data(withJSONObject: full)) ?? token.paymentData
    }

    nonisolated private static func typeString(_ type: PKPaymentMethodType) -> String {
        switch type {
        case .debit: return "debit"
        case .credit: return "credit"
        case .prepaid: return "prepaid"
        case .store: return "store"
        default: return "unknown"
        }
    }

    nonisolated func paymentAuthorizationControllerDidFinish(_ controller: PKPaymentAuthorizationController) {
        Task { @MainActor in
            controller.dismiss(completion: nil)
            onFinish?()
        }
    }
}

enum ApplePayRequestBuilder {
    /// Builds the `PKPaymentRequest` from the session (amount, currency) + elements (merchant
    /// country/name). `merchantIdentifier` is the app's Apple Pay merchant id (its entitlement).
    static func makeRequest(
        session: CheckoutSession,
        elements: ElementsSession,
        merchantIdentifier: String,
        collectBillingAddress: Bool = false,
        supportedNetworks: [PKPaymentNetwork] = [.visa, .masterCard]
    ) -> PKPaymentRequest {
        let request = PKPaymentRequest()
        request.merchantIdentifier = merchantIdentifier
        request.merchantCapabilities = [.threeDSecure, .credit, .debit]
        request.countryCode = elements.merchantCountry ?? "DE"
        request.currencyCode = session.currency.iso
        request.supportedNetworks = supportedNetworks
        // Request the buyer's billing contact from the wallet when billing collection is on, so the
        // wallet payment method carries a billing address like the manual card form.
        if collectBillingAddress {
            request.requiredBillingContactFields = [.postalAddress, .name]
        }

        let divisor = NSDecimalNumber(value: 10).raising(toPower: session.currency.scale)
        let amount = NSDecimalNumber(value: session.amountTotal).dividing(by: divisor)
        request.paymentSummaryItems = [
            PKPaymentSummaryItem(label: elements.merchantName ?? "Total", amount: amount),
        ]
        return request
    }

    /// Maps a wallet `PKContact` to a `BillingAddress` (Apple Pay's street is a single field, so it
    /// maps to `line1`). Returns `nil` when no usable address is present.
    static func billingAddress(from contact: PKContact?) -> BillingAddress? {
        guard let postal = contact?.postalAddress else { return nil }
        let nonEmpty = { (s: String) -> String? in s.isEmpty ? nil : s }
        let address = BillingAddress(
            line1: nonEmpty(postal.street),
            line2: nil,
            city: nonEmpty(postal.city),
            state: nonEmpty(postal.state),
            postalCode: nonEmpty(postal.postalCode),
            country: nonEmpty(postal.isoCountryCode.uppercased())
        )
        return address.isEmpty ? nil : address
    }

    /// The buyer's name from a wallet `PKContact`, or `nil`.
    static func contactName(_ contact: PKContact?) -> String? {
        guard let name = contact?.name else { return nil }
        let formatted = PersonNameComponentsFormatter().string(from: name)
        return formatted.isEmpty ? nil : formatted
    }
}
#endif
