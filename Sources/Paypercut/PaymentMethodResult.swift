import Foundation

/// A billing address collected on the sheet (or from a wallet). Mirrors the API's
/// `billing_details.address`.
public struct BillingAddress: Sendable, Equatable {
    public let line1: String?
    public let line2: String?
    public let city: String?
    public let state: String?
    public let postalCode: String?
    public let country: String?

    public init(line1: String? = nil, line2: String? = nil, city: String? = nil, state: String? = nil, postalCode: String? = nil, country: String? = nil) {
        self.line1 = line1
        self.line2 = line2
        self.city = city
        self.state = state
        self.postalCode = postalCode
        self.country = country
    }

    /// `true` when no field is set.
    public var isEmpty: Bool {
        [line1, line2, city, state, postalCode, country].allSatisfy { ($0 ?? "").isEmpty }
    }
}

/// Billing details produced with the payment method. Pass these to your backend as `billing_details`
/// when you confirm the payment.
public struct BillingDetails: Sendable, Equatable {
    public let name: String?
    public let email: String?
    public let phone: String?
    public let address: BillingAddress?

    public init(name: String? = nil, email: String? = nil, phone: String? = nil, address: BillingAddress? = nil) {
        self.name = name
        self.email = email
        self.phone = phone
        self.address = address
    }
}

/// A reusable payment method produced by the sheet — card, Apple Pay, or a selected saved card.
/// Hand `paymentMethodId` to your backend to confirm the payment server-to-server.
public struct PaymentMethodCreated: Sendable, Equatable {
    /// The `pm_…` id to charge on your backend.
    public let paymentMethodId: String
    /// Always `"card"` (Apple Pay produces a card-backed method).
    public let type: String
    /// `"apple_pay"` for a wallet, `nil` for a manual or saved card.
    public let wallet: String?
    /// Buyer email captured on the sheet, if any.
    public let billingEmail: String?
    /// The card should be saved for future payments: the buyer opted in (payment mode), or the sheet
    /// ran in setup or subscription mode, where this is always `true`. When `true`, your server sends
    /// `setup_future_usage` (`on_session` or `off_session`) together with `customer` when it creates or
    /// confirms the payment intent.
    public let saveForFutureUse: Bool
    /// Billing details collected on the sheet (name/email + address when billing collection is on).
    /// Pass these to your backend as `billing_details` when you confirm.
    public let billingDetails: BillingDetails?

    public init(
        paymentMethodId: String,
        type: String = "card",
        wallet: String? = nil,
        billingEmail: String? = nil,
        saveForFutureUse: Bool = false,
        billingDetails: BillingDetails? = nil
    ) {
        self.paymentMethodId = paymentMethodId
        self.type = type
        self.wallet = wallet
        self.billingEmail = billingEmail
        self.saveForFutureUse = saveForFutureUse
        self.billingDetails = billingDetails
    }
}

/// Terminal outcome of the payment sheet.
public enum PaymentMethodResult: Sendable {
    /// A payment method was produced (card / Apple Pay / saved card). Confirm it on your backend.
    case created(PaymentMethodCreated)
    /// A BLIK code was entered. BLIK is **not** a reusable payment method — your backend confirms
    /// the checkout with this code and polls the status. Codes are single-use and expire (~2 min).
    case blik(code: String)
    /// The buyer dismissed the sheet.
    case cancelled
    /// The sheet could not load, so no payment can be taken. The sheet finishes, like `.created` and
    /// `.cancelled`: dismiss it and show `message` (safe for the buyer) in your own UI. Payment
    /// attempts that fail while the sheet is open do not end it; they emit `PaypercutEvent.error` and
    /// let the buyer retry.
    case failed(message: String)
}
