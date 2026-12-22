import Foundation
import Combine

/// The payment sheet's screen state.
public enum PaymentSheetState {
    /// Loading the session + wallet config.
    case loading
    /// Ready to render — the session and elements session are available.
    case ready(CheckoutSession, ElementsSession)
    /// The session could not be loaded; the sheet can't render.
    case failed(String)
    /// A terminal outcome was produced.
    case result(PaymentMethodResult)
}

/// Drives the payment sheet: loads the session + wallet config, produces a payment method (or a
/// BLIK code), and emits events/results. Depends only on `Paypercut` and the tokenizer
/// protocols, so it is fully testable with fakes — no SwiftUI or tokenization dependencies required.
@MainActor
public final class PaymentSheetViewModel: ObservableObject {
    @Published public private(set) var state: PaymentSheetState = .loading
    /// True while a payment method is being produced — the sheet blocks input meanwhile.
    @Published public private(set) var isBusy = false
    /// A buyer-safe error shown inline in the sheet during a payment attempt.
    @Published public private(set) var inlineError: String?

    private let checkout: Paypercut
    private let cardTokenizer: CardTokenizer
    private let walletTokenizer: WalletTokenizer?
    /// Optional 3-D Secure provider. When set, manual-card tokenization runs 3DS before the payment
    /// method is created; `nil` skips 3DS.
    private let threeDSProvider: ThreeDSProvider?
    /// The app's Apple Pay merchant identifier; `nil` hides Apple Pay.
    private let applePayMerchantIdentifier: String?
    private let onEvent: (PaypercutEvent) -> Void
    private let onResult: (PaymentMethodResult) -> Void

    private var session: CheckoutSession?
    private var elements: ElementsSession?
    private var nativeApplePay: ElementsSession.NativeApplePay?

    init(
        checkout: Paypercut,
        cardTokenizer: CardTokenizer,
        walletTokenizer: WalletTokenizer?,
        threeDSProvider: ThreeDSProvider? = nil,
        applePayMerchantIdentifier: String? = nil,
        onEvent: @escaping (PaypercutEvent) -> Void,
        onResult: @escaping (PaymentMethodResult) -> Void
    ) {
        self.checkout = checkout
        self.cardTokenizer = cardTokenizer
        self.walletTokenizer = walletTokenizer
        self.threeDSProvider = threeDSProvider
        self.applePayMerchantIdentifier = applePayMerchantIdentifier
        self.onEvent = onEvent
        self.onResult = onResult
    }

    // MARK: - Loading

    /// Loads the read-only session (amount, saved cards, method types) then the elements session
    /// (tokenization public key + wallet config). Both are required to render. With an Apple Pay
    /// merchant identifier, the native-app session is fetched alongside; it only decides Apple Pay.
    public func load() async {
        state = .loading
        inlineError = nil
        nativeApplePay = nil
        let cfg = checkout.config
        do {
            let session = checkout.session()
            self.session = session
            async let applePay = loadNativeApplePay(session)
            // `referrer_host` is required to receive the tokenization key.
            let elements = try await checkout.elementsSessionAPI().fetch(
                currency: session.currency.iso,
                amount: session.amountTotal,
                mode: session.mode ?? "payment",
                // The methods the integrator passed at SDK init.
                paymentMethodTypes: cfg.paymentMethodTypes,
                referrerHost: checkout.config.environment.bffBaseURL.host
            )
            try elements.verifyAccount(cfg.account)
            self.elements = elements
            nativeApplePay = await applePay
            state = .ready(session, elements)
            onEvent(.loaded)
        } catch {
            let message = report(error, stage: .sessionLoad)
            state = .failed(message)
            onEvent(.error(code: Self.apiCode(error), message: message))
        }
    }

    /// The native Apple Pay wallet for the configured merchant identifier, or `nil` when Apple Pay is
    /// not available. A failure here hides Apple Pay; the rest of the sheet still loads.
    private func loadNativeApplePay(_ session: CheckoutSession) async -> ElementsSession.NativeApplePay? {
        guard walletTokenizer != nil, let identifier = applePayMerchantIdentifier, !identifier.isEmpty else { return nil }
        do {
            let native = try await checkout.elementsSessionAPI().fetchNativeApplePay(
                mobileAppId: identifier,
                currency: session.currency.iso,
                amount: session.amountTotal,
                mode: session.mode ?? "payment"
            )
            try native.verifyAccount(checkout.config.account)
            return native.nativeApplePay(for: identifier)
        } catch {
            return nil
        }
    }

    // MARK: - Availability (for the view)

    public var savedPaymentMethods: [CheckoutSession.SavedPaymentMethod] {
        // Setup mode exists to capture a new card to save, so existing saved methods aren't offered.
        guard !isSetupMode else { return [] }
        return session?.customer?.paymentMethods ?? []
    }

    public var blikEnabled: Bool { session?.enables("blik") ?? false }

    /// The known customer's email (`customerEmail`, or the session's customer). When set, the sheet
    /// uses it instead of prompting the buyer for one.
    public var attachedCustomerEmail: String? {
        if let configured = configuredCustomerEmail { return configured }
        guard session?.customer?.id != nil else { return nil }
        return session?.customer?.email
    }

    /// Whether a customer email is known — the email field is hidden in that case.
    public var hasAttachedCustomer: Bool { configuredCustomerEmail != nil || session?.customer?.id != nil }

    /// A non-empty customer email supplied via config (headless).
    private var configuredCustomerEmail: String? {
        let trimmed = checkout.config.customerEmail?.trimmingCharacters(in: .whitespaces)
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }


    public var methodTypes: [String] {
        let ordered = elements?.orderedPaymentMethodTypesAndWallets ?? []
        let requested = session?.paymentMethodTypes ?? []
        let allowed = requested.isEmpty ? ordered : ordered.filter { requested.contains($0) }
        return allowed.filter { $0 == "card" || $0 == "blik" }
    }

    /// Payment mode (vs setup/subscription).
    public var isPaymentMode: Bool { (session?.mode ?? "payment") == "payment" }

    /// Setup mode captures a card for later use rather than charging now — the CTA reads "Save card".
    public var isSetupMode: Bool { (session?.mode ?? "payment") == "setup" }

    /// Whether to show the buyer's "save card" checkbox in the card form: the checkout allows saving
    /// (`payment_method_save == "enabled"`, always so in setup mode), the merchant hasn't already
    /// forced it via `setup_future_usage`, and the mode is payment or setup. In setup mode the checkbox
    /// is required consent — the CTA stays disabled until it is ticked.
    /// Whether to collect a billing address (card form + wallets). `required` always collects; `auto`
    /// collects only when the integrator supplied a non-empty `billingAddress` prefill.
    public var collectBillingAddress: Bool {
        // Setup mode (Add Card) just saves the card — never collect a billing address, regardless of
        // the integrator's `billingAddressCollection`.
        guard !isSetupMode else { return false }
        switch checkout.config.billingAddressCollection {
        case .required: return true
        case .auto: return !(checkout.config.billingAddress?.isEmpty ?? true)
        }
    }

    /// The buyer's save-card opt-in. Payment mode only: setup and subscription always save the card, so
    /// there is nothing to ask.
    public var showSaveCardCheckbox: Bool {
        guard session?.setupFutureUsage == nil, isPaymentMode else { return false }
        return session?.savedPaymentMethodOptions?.paymentMethodSave == "enabled"
    }

    /// Apple Pay is offerable only when a wallet tokenizer is wired and the native-app session returned
    /// an active registration for the app's merchant identifier.
    public var applePayConfigured: Bool { walletTokenizer != nil && nativeApplePay != nil }

    // MARK: - Actions

    /// Tokenizes the entered card and produces a payment method. `save` mints a reusable token so the
    /// card can be charged again later; otherwise a single-use token intent.
    public func payWithCard(email: String?, name: String? = nil, save: Bool = false, billing: BillingAddress? = nil) async {
        guard case .ready = state, !isBusy, let btKey = elements?.btPublicKey else { return }
        beginProcessing()
        defer { isBusy = false }
        // Create the confirmation session up front so both success and failure can be recorded on it.
        // Without it the payment method would fail later with an unrelated error, so stop here.
        do {
            try await createConfirmationSession(wallet: nil)
        } catch {
            fail(error, stage: .confirmationSession)
            return
        }
        do {
            let tokenized: TokenizedCard
            do {
                tokenized = try await cardTokenizer.tokenizeCard(btPublicKey: btKey, mode: tokenizationMode(save: save))
            } catch {
                await recordTokenizationFailed(wallet: nil, error: error)
                // A structured API error surfaced during tokenization (e.g. the vault relayed a
                // decline) keeps its own code + buyer-safe message; a raw vault/transport failure is
                // tagged generically as tokenization_failed so we never leak internals.
                if case .api? = error as? PaypercutError {
                    fail(error, stage: .tokenization)
                } else {
                    fail(PaypercutError.api(code: "tokenization_failed", serverMessage: "", httpStatus: 0), stage: .tokenization, detail: String(describing: error))
                }
                return
            }
            try await recordTokenizationSucceeded(tokenized)
            // 3DS runs for every manual card so the payment method created from it carries the
            // authenticated evidence.
            if let threeDSProvider, tokenized.threeDSTokenId != nil, let confirmationSessionId = checkout.lastConfirmationSessionId {
                let api = checkout.confirmationSessionAPI()
                // Create the 3DS session, authenticate, then poll to settle.
                do {
                    let threeDSSessionId = try await api.createThreeDSSession(confirmationSessionId: confirmationSessionId)
                    checkout.lastThreeDSSessionId = threeDSSessionId
                } catch {
                }
                let auth: ThreeDSAuthentication
                do {
                    auth = try await threeDSProvider.authenticate(
                        tokenId: tokenized.tokenId,
                        tokenIntentId: tokenized.tokenIntentId,
                        cardBrand: tokenized.brand,
                        btPublicKey: btKey,
                        livemode: session?.livemode ?? false,
                        cardholderName: name,
                        cardholderEmail: email,
                        threeDSSessionId: checkout.lastThreeDSSessionId,
                        // Let the ACS decide (no forced challenge); the step-up retrigger forces one.
                        requestChallenge: false
                    )
                } catch let failure as ThreeDSSessionStartFailure {
                    guard failure.unsupportedMessageVersion != nil, checkout.config.proceedOnThreeDSUnavailable else {
                        fail(
                            await checkout.reportThreeDSSessionStartFailure(failure),
                            stage: .threeDS,
                            detail: failure.reportDetail,
                            messageKey: failure.messageKey
                        )
                        return
                    }
                    // The card's 3-D Secure version can't run in the app: with
                    // `proceedOnThreeDSUnavailable`, continue without it, as for an `unavailable` result.
                    await checkout.recordThreeDSSessionStartFailure(failure)
                    auth = ThreeDSAuthentication(outcome: .authenticated(nil))
                }
                switch auth.outcome {
                case let .failed(reason):
                    fail(PaypercutError.api(code: "threeds_authentication_failed", serverMessage: "", httpStatus: 0), stage: .threeDS, detail: reason)
                    return
                case .authenticated:
                    // Poll the 3DS session until it settles on the server-verified outcome.
                    if let threeDSSessionId = checkout.lastThreeDSSessionId {
                        await api.pollThreeDSSessionUntilTerminal(threeDSSessionId: threeDSSessionId)
                    }
                }
            }
            try await produce(tokenized, email: email, name: name, saveForFutureUse: save, billing: billing, confirmationSessionId: checkout.lastConfirmationSessionId)
        } catch {
            fail(error, stage: .paymentMethodCreate)
        }
    }

    /// Produces a payment method from an authorized Apple Pay payment (raw `PKPaymentToken.paymentData`).
    /// Called by the PassKit coordinator once the buyer authorizes. Returns whether a payment method
    /// was produced, so the coordinator can show success/failure in the Apple Pay sheet.
    @discardableResult
    public func payWithApplePay(applePaymentData: Data, email: String?, name: String? = nil, billing: BillingAddress? = nil) async -> Bool {
        guard case .ready = state, !isBusy,
              let walletTokenizer, let applePay = nativeApplePay else { return false }
        let livemode = session?.livemode ?? false
        beginProcessing()
        defer { isBusy = false }
        do {
            let tokenized: TokenizedCard
            do {
                tokenized = try await walletTokenizer.tokenizeApplePay(
                    applePaymentData: applePaymentData,
                    btPublicKey: applePay.publicKey,
                    merchantRegistrationId: applePay.registrationId,
                    livemode: livemode
                )
            } catch {
                reportWalletTokenizationFailed(wallet: "apple_pay", error: error)
                fail(PaypercutError.api(code: "tokenization_failed", serverMessage: "", httpStatus: 0), stage: .wallet, detail: String(describing: error))
                return false
            }
            try await produce(tokenized, email: email, name: name, billing: billing)
            return true
        } catch {
            fail(error, stage: .paymentMethodCreate)
            return false
        }
    }

    /// Selects an existing saved card — emits its `pm_…` directly. **No** network call, nothing
    /// re-created.
    public func useSavedPaymentMethod(id: String, email: String?) {
        guard case .ready = state, !isBusy else { return }
        emitCreated(paymentMethodId: id, wallet: nil, email: email)
    }

    /// Emits an entered BLIK code. BLIK is not a reusable payment method — the integrator's backend
    /// confirms the checkout with the code and polls.
    public func submitBlik(code: String) {
        guard case .ready = state, !isBusy else { return }
        onEvent(.blikCodeEntered(code: code))
        finish(.blik(code: code))
    }

    /// The buyer dismissed the sheet.
    public func cancel() {
        finish(.cancelled)
    }

    // MARK: - Internals

    /// Creates the confirmation session for this attempt and retains its id on the `Paypercut`
    /// instance. The payment method is created from it (card details and 3-D Secure), so a failure
    /// throws; the previous attempt's id is cleared first so it is never reused.
    private func createConfirmationSession(wallet: String?) async throws {
        checkout.lastConfirmationSessionId = nil
        checkout.lastConfirmationSessionId = try await checkout.confirmationSessionAPI().create(
            amount: checkout.config.amount,
            currency: checkout.config.currency,
            customer: checkout.config.requestCustomer,
            wallet: wallet
        )
    }

    /// Records `tokenization_succeeded` on the confirmation session; the payment method takes its
    /// card details from this record, so a failure throws.
    private func recordTokenizationSucceeded(_ tokenized: TokenizedCard) async throws {
        guard let id = checkout.lastConfirmationSessionId else { return }
        try await checkout.confirmationSessionAPI().sendTokenizationSucceeded(confirmationSessionId: id, tokenized: tokenized)
    }

    /// Records `tokenization_failed` on the confirmation session when on-device tokenization fails.
    /// Best-effort.
    private func recordTokenizationFailed(wallet: String?, error: Error) async {
        guard let id = checkout.lastConfirmationSessionId else { return }
        do {
            try await checkout.confirmationSessionAPI().sendTokenizationFailed(
                confirmationSessionId: id,
                wallet: wallet,
                errorMessage: String(describing: error)
            )
        } catch {
        }
    }

    /// Records a wallet tokenization failure. A wallet payment has no confirmation session yet, so one
    /// is created for the report. Best-effort and off the payment path.
    private func reportWalletTokenizationFailed(wallet: String, error: Error) {
        let api = checkout.confirmationSessionAPI()
        let config = checkout.config
        let errorMessage = String(describing: error)
        Task {
            do {
                let id = try await api.create(amount: config.amount, currency: config.currency, customer: config.requestCustomer, wallet: wallet)
                try await api.sendTokenizationFailed(confirmationSessionId: id, wallet: wallet, errorMessage: errorMessage)
            } catch {
            }
        }
    }

    private func produce(_ tokenized: TokenizedCard, email: String?, name: String? = nil, threeDSProof: ThreeDSProof? = nil, saveForFutureUse: Bool = false, billing: BillingAddress? = nil, confirmationSessionId: String? = nil) async throws {
        let paymentMethodId = try await checkout.paymentMethodAPI()
            .create(tokenized.toCreatePaymentMethodRequest(email: email, name: name, threeDSProof: threeDSProof, billingAddress: billing, confirmationSessionId: confirmationSessionId))
        emitCreated(paymentMethodId: paymentMethodId, wallet: tokenized.wallet, email: email, name: name, saveForFutureUse: saveForFutureUse, billing: billing)
    }

    private func emitCreated(paymentMethodId: String, wallet: String?, email: String?, name: String? = nil, saveForFutureUse: Bool = false, billing: BillingAddress? = nil) {
        let saveForFutureUse = checkout.config.mode.savesCardForFutureUse || saveForFutureUse
        onEvent(.paymentMethodCreated(paymentMethodId: paymentMethodId, type: "card", wallet: wallet, saveForFutureUse: saveForFutureUse))
        let details = BillingDetails(name: name, email: email, phone: nil, address: (billing?.isEmpty == false) ? billing : nil)
        finish(.created(PaymentMethodCreated(
            paymentMethodId: paymentMethodId, type: "card", wallet: wallet, billingEmail: email,
            saveForFutureUse: saveForFutureUse, billingDetails: details
        )))
    }

    private func finish(_ result: PaymentMethodResult) {
        onResult(result)
        state = .result(result)
    }

    private func beginProcessing() {
        isBusy = true
        inlineError = nil
        onEvent(.processing)
    }

    private func fail(_ error: Error, stage: PaypercutErrorDetails.Stage, detail: String? = nil, messageKey: String? = nil) {
        let message = report(error, stage: stage, detail: detail, messageKey: messageKey)
        inlineError = message
        onEvent(.error(code: Self.apiCode(error), message: message))
    }

    /// Builds the buyer's message for `error`, records it with its technical detail on
    /// `Paypercut.lastError`, and returns the message.
    /// `messageKey` replaces the code's preset when one stage-specific message applies.
    private func report(_ error: Error, stage: PaypercutErrorDetails.Stage, detail: String? = nil, messageKey: String? = nil) -> String {
        let requestId: String? = if case let .api(_, _, status)? = error as? PaypercutError, status > 0 {
            checkout.requestIds.take()
        } else {
            nil
        }
        let message = messageKey.map(localized) ?? messageFor(error, requestId: requestId)
        let details = PaypercutErrorDetails(
            code: Self.apiCode(error),
            message: message,
            detail: detail ?? Self.technicalDetail(error),
            requestId: requestId,
            stage: stage
        )
        checkout.lastError = details
        if checkout.config.enableLogging {
            print("[Paypercut] error stage=\(stage.rawValue) code=\(details.code ?? "-") request=\(requestId ?? "-") detail=\(details.detail ?? "-")")
        }
        return message
    }

    /// The buyer's message: the code's localized preset, otherwise the generic message with a reference
    /// the integrator and Paypercut support can trace. API and provider text is never shown to the
    /// buyer.
    func messageFor(_ error: Error, requestId: String?) -> String {
        if let key = Self.presetKey(for: Self.apiCode(error)) { return localized(key) }
        return localized("ppc.error.generic") + "\n" + Self.reference(for: error, requestId: requestId)
    }

    /// `Ref: <code>` (`network` for a connection failure), plus the request id when known.
    static func reference(for error: Error, requestId: String?) -> String {
        let code: String
        switch error as? PaypercutError {
        case let .api(apiCode, _, status)?:
            code = apiCode ?? (status > 0 ? "http_\(status)" : "error")
        case .transport?:
            code = "network"
        case .decoding?:
            code = "invalid_response"
        case nil:
            code = "error"
        }
        return "Ref: " + ([code] + [requestId].compactMap { $0 }).joined(separator: " · ")
    }

    private static func technicalDetail(_ error: Error) -> String {
        switch error as? PaypercutError {
        case let .api(code, serverMessage, status)?:
            return [status > 0 ? "HTTP \(status)" : nil, code, serverMessage.isEmpty ? nil : serverMessage]
                .compactMap { $0 }.joined(separator: " ")
        case let .transport(underlying)?:
            return underlying
        case let .decoding(underlying)?:
            return underlying
        case nil:
            return String(describing: error)
        }
    }

    private func localized(_ key: String) -> String {
        Localization.string(key, locale: checkout.config.locale)
    }

    /// Error code → localized preset key. Codes without a preset fall through to the generic message
    /// with a reference.
    private static func presetKey(for code: String?) -> String? {
        switch code {
        case "card_declined":
            return "ppc.error.cardDeclined"
        case "authentication_failed", "threeds_authentication_failed":
            return "ppc.error.authenticationFailed"
        case "threeds_error", "threeds_canceled", "threeds_unavailable":
            return "ppc.error.threeds"
        case "session_expired":
            return "ppc.error.sessionExpired"
        case "payment_unavailable", "payment_method_unavailable", "payment_method_temporarily_unavailable":
            return "ppc.error.paymentUnavailable"
        case "wallet_not_available", "wallet_authentication_canceled":
            return "ppc.error.walletUnavailable"
        default:
            return nil
        }
    }

    /// A reusable token is minted when the buyer opts to save, the mode isn't a plain payment
    /// (setup/subscription), or the merchant forces it via `setup_future_usage`; otherwise a
    /// single-use token intent.
    private func tokenizationMode(save: Bool = false) -> TokenizationMode {
        let forced = (session?.mode ?? "payment") != "payment" || session?.setupFutureUsage != nil
        return (save || forced) ? .setup : .payment
    }

    private static func apiCode(_ error: Error) -> String? {
        guard case let .api(code, _, _)? = error as? PaypercutError else { return nil }
        return code
    }
}
