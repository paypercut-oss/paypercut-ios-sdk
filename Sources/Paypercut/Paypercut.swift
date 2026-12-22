import Foundation

/// Public entry point. Construct it with your publishable key + the transaction context, then present
/// the payment sheet (`paymentSheet(onEvent:onResult:)`, added in the iOS UI layer). The sheet renders
/// the enabled methods, tokenizes on-device, and returns a payment method for your backend to charge.
/// No checkout session is created or required.
public final class Paypercut: @unchecked Sendable {
    public let config: PaypercutConfig

    /// URLSession used by the API clients. Defaults to `.shared`; injectable for tests.
    private let urlSession: URLSession

    /// The session created during the most recent card tokenization. Retained so a later 3-D Secure
    /// retrigger can be tied back to the same card.
    public internal(set) var lastConfirmationSessionId: String?

    /// The 3-D Secure session created by the most recent `handleNextAction` retrigger.
    public internal(set) var lastThreeDSSessionId: String?

    /// The most recent error the payment sheet showed the buyer, with its technical detail.
    public internal(set) var lastError: PaypercutErrorDetails?

    /// The request id of the latest failed API response, referenced in the buyer's error message.
    let requestIds = RequestIdTracker()

    public convenience init(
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
        self.init(config: PaypercutConfig(
            publishableKey: publishableKey,
            account: PaypercutConfig.trimmedAccount(account),
            amount: amount,
            currency: currency,
            currencyScale: currencyScale,
            mode: mode,
            submitType: submitType,
            paymentMethodTypes: paymentMethodTypes,
            savedPaymentMethods: savedPaymentMethods,
            allowSaveCard: allowSaveCard,
            billingAddressCollection: billingAddressCollection,
            billingAddress: billingAddress,
            customerEmail: customerEmail,
            customer: customer,
            environment: environment,
            locale: locale,
            appearance: appearance,
            applePayMerchantIdentifier: applePayMerchantIdentifier,
            enableLogging: enableLogging,
            proceedOnThreeDSUnavailable: proceedOnThreeDSUnavailable
        ))
    }

    public convenience init(config: PaypercutConfig) {
        self.init(config: config, urlSession: .shared)
    }

    init(config: PaypercutConfig, urlSession: URLSession) {
        self.config = config
        self.urlSession = urlSession
    }

    // MARK: - Internal wiring (used by the payment-sheet view model)

    /// Paypercut API client (publishable key).
    func apiClient() -> APIClient {
        APIClient(baseURL: config.environment.apiBaseURL, account: config.account, enableLogging: config.enableLogging, session: urlSession, requestIds: requestIds)
    }

    /// Client for the 3-D Secure endpoints.
    func bffClient() -> APIClient {
        APIClient(baseURL: config.environment.bffBaseURL, account: config.account, enableLogging: config.enableLogging, session: urlSession, requestIds: requestIds)
    }

    func paymentMethodAPI() -> PaymentMethodAPI {
        PaymentMethodAPI(client: apiClient(), publishableKey: config.publishableKey, customer: config.requestCustomer)
    }

    func elementsSessionAPI() -> ElementsSessionAPI {
        ElementsSessionAPI(client: apiClient(), publishableKey: config.publishableKey)
    }

    /// Confirmation-session client (publishable key) — records the tokenization for a later 3-D Secure
    /// retrigger.
    func confirmationSessionAPI() -> ConfirmationSessionAPI {
        ConfirmationSessionAPI(
            baseURL: config.environment.apiBaseURL,
            publishableKey: config.publishableKey,
            account: config.account,
            customer: config.requestCustomer,
            session: urlSession,
            enableLogging: config.enableLogging,
            requestIds: requestIds
        )
    }

    /// Builds the session the sheet renders from the config. Integrator-supplied saved methods become
    /// the customer's payment methods so the existing saved-card UI renders them unchanged.
    func session() -> CheckoutSession {
        let methods = config.savedPaymentMethods.map { pm in
            CheckoutSession.SavedPaymentMethod(
                id: pm.id,
                type: "card",
                card: CheckoutSession.SavedPaymentMethod.Card(
                    brand: pm.brand, last4: pm.last4, expMonth: pm.expMonth, expYear: pm.expYear
                )
            )
        }
        let customer = methods.isEmpty
            ? nil
            : CheckoutSession.Customer(id: nil, email: nil, paymentMethods: methods)
        return CheckoutSession(
            id: "headless",
            amountTotal: config.amount,
            currency: CheckoutSession.Currency(iso: config.currency, scale: config.currencyScale),
            paymentMethodTypes: config.paymentMethodTypes,
            status: "open",
            mode: config.mode.rawValue,
            submitType: config.submitType.rawValue,
            // No checkout to declare live/test; infer from the publishable key.
            livemode: config.publishableKey.hasPrefix("pk_live"),
            customer: customer,
            savedPaymentMethodOptions: config.allowSaveCard
                ? CheckoutSession.SavedPaymentMethodOptions(paymentMethodSave: "enabled")
                : nil,
            paymentIntent: nil
        )
    }
}
