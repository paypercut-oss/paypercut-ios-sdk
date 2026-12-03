import Foundation

/// The session the sheet renders, built from `PaypercutConfig` — no checkout is fetched. Carries the
/// amount, currency, enabled method types, and any saved cards.
///
/// Decoded with `.convertFromSnakeCase`, so JSON `amount_total` maps to `amountTotal`, etc.
/// The response carries **no** `key`; the publishable key comes from `PaypercutConfig`.
public struct CheckoutSession: Decodable, Sendable {
    public let id: String
    public let amountTotal: Int
    public let currency: Currency
    public let paymentMethodTypes: [String]
    public let status: String
    public let mode: String?
    /// The button-label intent from the checkout: `pay` / `book` / `donate` / `subscribe` (or `auto`
    /// / absent → treated as `pay`). Drives the Pay and wallet button labels.
    public let submitType: String?
    /// `false` for a sandbox/test checkout — used to inject BT's mock Apple Pay data in test mode.
    public let livemode: Bool?
    public let customer: Customer?
    /// Merchant policy for saving cards on this checkout. `paymentMethodSave == "enabled"` is what
    /// surfaces the buyer-facing "save card" checkbox (alongside the mode / `setupFutureUsage` rules).
    public let savedPaymentMethodOptions: SavedPaymentMethodOptions?
    /// The (optionally expanded) payment intent — used only to read `setup_future_usage`.
    public let paymentIntent: PaymentIntentRef?

    /// `payment_intent.setup_future_usage`, or `nil` when the intent is unexpanded (a bare id string)
    /// or the field is absent. When non-nil the merchant already forces future usage, so the buyer
    /// "save card" checkbox is suppressed and tokenization is reusable regardless of the checkbox.
    public var setupFutureUsage: String? { paymentIntent?.setupFutureUsage }

    public struct Currency: Decodable, Sendable {
        public let iso: String
        public let scale: Int
    }

    public struct SavedPaymentMethodOptions: Decodable, Sendable {
        /// `"enabled"` / `"disabled"` — whether the buyer may opt to save the card.
        public let paymentMethodSave: String?
    }

    /// Decodes `payment_intent`, which the API returns either as a bare id string (unexpanded) or an
    /// expanded object. Only `setup_future_usage` is read; a bare-string intent decodes to `nil`.
    public struct PaymentIntentRef: Decodable, Sendable {
        public let setupFutureUsage: String?

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let expanded = try? container.decode(Expanded.self) {
                setupFutureUsage = expanded.setupFutureUsage
            } else {
                setupFutureUsage = nil
            }
        }

        private struct Expanded: Decodable { let setupFutureUsage: String? }
    }

    public struct Customer: Decodable, Sendable {
        public let id: String?
        /// The customer's email — used instead of prompting the buyer when it is known.
        public let email: String?
        public let paymentMethods: [SavedPaymentMethod]?
    }

    /// A saved, reusable payment method offered for one-tap selection. Emitting its `id` does not
    /// re-create anything — the SDK returns the existing `pm_…` as-is.
    public struct SavedPaymentMethod: Decodable, Sendable {
        public let id: String
        public let type: String?
        public let card: Card?

        public struct Card: Decodable, Sendable {
            public let brand: String?
            public let last4: String?
            public let expMonth: Int?
            public let expYear: Int?
        }
    }

    /// Whether the session enables a given method type (`"card"`, `"blik"`, …).
    public func enables(_ methodType: String) -> Bool {
        paymentMethodTypes.contains(methodType)
    }
}
