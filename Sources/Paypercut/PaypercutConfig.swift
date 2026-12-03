import Foundation

/// A saved payment method the integrator supplies at init (fetched server-to-server). When one or
/// more are passed, the sheet offers them for one-tap selection; selecting one returns its `pm_…`
/// as-is (no tokenization).
public struct SavedPaymentMethodInput: Sendable, Equatable {
    public let id: String
    public let brand: String?
    public let last4: String?
    public let expMonth: Int?
    public let expYear: Int?

    public init(id: String, brand: String? = nil, last4: String? = nil, expMonth: Int? = nil, expYear: Int? = nil) {
        self.id = id
        self.brand = brand
        self.last4 = last4
        self.expMonth = expMonth
        self.expYear = expYear
    }
}

/// Immutable configuration for a payment sheet. The integrator supplies the transaction context
/// directly — `publishableKey` (which resolves the account) plus `amount`/`currency`. The sheet
/// tokenizes on-device and returns a payment method for your backend to charge. No checkout session
/// is created or required.
public struct PaypercutConfig: Sendable {
    /// Your Paypercut publishable key (`pk_test_…` / `pk_live_…`) — resolves the account.
    public let publishableKey: String
    /// Connected account to act on, when a platform publishable key operates on behalf of one of its
    /// accounts. Must be printable ASCII with no surrounding whitespace. `nil` uses the publishable
    /// key's own account. Fixed for the instance — create a new `Paypercut` to switch accounts.
    public let account: String?
    /// Transaction total in minor units.
    public let amount: Int
    /// ISO 4217 currency code.
    public let currency: String
    /// Minor-unit exponent for `currency` (e.g. 2 for EUR/USD, 0 for JPY).
    public let currencyScale: Int
    /// `.payment` or `.setup` — drives tokenization + card saving.
    public let mode: PaymentMode
    /// The submit-type intent driving the pay / wallet button verb (`auto`/`pay` → "Pay <amount>";
    /// `book`/`donate`/`subscribe` → the bare verb). Ignored in `setup` mode, where the button always
    /// reads "Save card".
    public let submitType: SubmitType
    /// Which methods the sheet renders (e.g. `["card"]`, `["card", "blik"]`). Wallets are gated
    /// separately by device + account support, not by this list.
    public let paymentMethodTypes: [String]
    /// Saved methods to offer, supplied by the integrator. Rendered only when non-empty.
    public let savedPaymentMethods: [SavedPaymentMethodInput]
    /// Offer the buyer a "save card" checkbox on the card form (payment mode). In `setup` mode saving
    /// is implicit and the checkbox always appears as required consent.
    public let allowSaveCard: Bool
    /// A known customer email (e.g. the selected customer). When set, the sheet hides its email field
    /// and uses this for billing + 3-D Secure cardholder info.
    public let customerEmail: String?
    /// A known customer id (`01…`), when the integrator has selected one. Attributes the payment method
    /// to that customer.
    public let customer: String?
    /// Whether the card form collects a billing address. `auto` (default) collects it only when a
    /// `billingAddress` prefill is supplied; `required` always collects it.
    public let billingAddressCollection: BillingAddressCollection
    /// Pre-fill the billing address (e.g. from a customer you already hold). With `auto` this is also
    /// what turns billing collection on. A complete prefill renders collapsed with a summary; an
    /// incomplete one starts expanded with the missing required fields flagged.
    public let billingAddress: BillingAddress?
    public let environment: PaypercutEnvironment
    /// BCP-47 tag driving the sheet language; `nil` uses the device locale.
    public let locale: String?
    public let appearance: Appearance
    /// Your app's Apple Pay merchant identifier (`merchant.…`). `nil` hides Apple Pay.
    public let applePayMerchantIdentifier: String?
    /// Verbose logging for development only — never enable in production.
    public let enableLogging: Bool
    /// When 3-D Secure comes back `unavailable`, proceed with the payment (no liability shift) instead
    /// of treating it as a failure. Defaults to `false` (fail-closed).
    public let proceedOnThreeDSUnavailable: Bool

    public init(
        publishableKey: String,
        account: String? = nil,
        amount: Int,
        currency: String,
        currencyScale: Int = 2,
        mode: PaymentMode = .payment,
        submitType: SubmitType = .auto,
        paymentMethodTypes: [String] = ["card"],
        savedPaymentMethods: [SavedPaymentMethodInput] = [],
        allowSaveCard: Bool = true,
        billingAddressCollection: BillingAddressCollection = .auto,
        billingAddress: BillingAddress? = nil,
        customerEmail: String? = nil,
        customer: String? = nil,
        environment: PaypercutEnvironment = .prod,
        locale: String? = nil,
        appearance: Appearance = Appearance(),
        applePayMerchantIdentifier: String? = nil,
        enableLogging: Bool = false,
        proceedOnThreeDSUnavailable: Bool = false
    ) {
        precondition(!publishableKey.isEmpty, "PaypercutConfig.publishableKey must not be empty")
        precondition(!currency.isEmpty, "PaypercutConfig.currency must not be empty")
        self.publishableKey = publishableKey
        if let error = Self.accountValidationError(account) { preconditionFailure(error.message) }
        self.account = account
        self.amount = amount
        self.currency = currency
        self.currencyScale = currencyScale
        self.mode = mode
        self.submitType = submitType
        self.paymentMethodTypes = paymentMethodTypes
        self.savedPaymentMethods = savedPaymentMethods
        self.allowSaveCard = allowSaveCard
        self.billingAddressCollection = billingAddressCollection
        self.billingAddress = billingAddress
        self.customerEmail = customerEmail
        self.customer = customer
        self.environment = environment
        self.locale = locale
        self.appearance = appearance
        self.applePayMerchantIdentifier = applePayMerchantIdentifier
        self.enableLogging = enableLogging
        self.proceedOnThreeDSUnavailable = proceedOnThreeDSUnavailable
    }

    /// `customer` with surrounding whitespace removed, or `nil` when unset or blank.
    var requestCustomer: String? {
        guard let trimmed = customer?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    struct InvalidAccount: Error, Equatable {
        let message: String
    }

    /// Surrounding ASCII whitespace removed; `Paypercut(...)` applies this before building the config.
    static func trimmedAccount(_ account: String?) -> String? {
        account?.trimmingCharacters(in: asciiWhitespace)
    }

    /// Why `account` is not acceptable as-is, or `nil` when it is. It must be printable ASCII
    /// (0x20–0x7E) with no surrounding whitespace. A blank value passes and is sent empty so the
    /// server rejects it rather than silently falling back to the default account.
    static func accountValidationError(_ account: String?) -> InvalidAccount? {
        guard let account, let trimmed = trimmedAccount(account) else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) else {
            return InvalidAccount(message: "account must contain only printable ASCII characters")
        }
        guard trimmed == account else {
            return InvalidAccount(message: "account must not have surrounding whitespace")
        }
        return nil
    }

    private static let asciiWhitespace = CharacterSet(charactersIn: " \t\n\r\u{0B}\u{0C}")
}
