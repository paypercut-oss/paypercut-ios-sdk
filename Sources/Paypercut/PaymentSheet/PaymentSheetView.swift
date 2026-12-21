#if canImport(BasisTheoryElements)
import SwiftUI
import PassKit

/// The payment sheet. Loads the session, renders the enabled methods (saved cards, card form, Apple
/// Pay, BLIK), blocks input while producing a payment method, and surfaces inline errors. Terminal
/// outcomes are delivered through the `onResult` passed to `paymentSheet(...)`.
struct PaymentSheetView: View {
    @StateObject private var viewModel: PaymentSheetViewModel
    @StateObject private var cardElements: BasisTheoryCardElements
    @State private var applePay = ApplePayCoordinator()
    @State private var email = ""
    @State private var cardholderName = ""
    @State private var blikCode = ""
    /// The buyer's "save card" opt-in. Rendered only when `viewModel.showSaveCardCheckbox` is true;
    /// in setup mode it is required consent (the CTA stays disabled until it is checked).
    @State private var saveCard = false
    /// Billing-address fields — collected only when `viewModel.collectBillingAddress` is true.
    @State private var billing = BillingAddressForm(prefill: nil)
    /// Billing section expansion: collapsed (summary) only for a complete prefill.
    @State private var billingExpanded = true
    /// One unified selection across saved cards, a new card, and BLIK — so exactly one row is ever
    /// active. `nil` until seeded to `defaultChoice`.
    @State private var choice: PaymentChoice?

    /// The buyer's active payment-method choice in the unified selector.
    private enum PaymentChoice: Equatable {
        case saved(String)
        case newCard
        case blik
    }

    private let theme: PaypercutTheme
    private let applePayMerchantIdentifier: String?
    /// BCP-47 tag from config; `nil` follows the device locale.
    private let locale: String?

    @MainActor
    init(
        checkout: Paypercut,
        applePayMerchantIdentifier: String?,
        theme: PaypercutTheme,
        onEvent: @escaping (PaypercutEvent) -> Void,
        onResult: @escaping (PaymentMethodResult) -> Void
    ) {
        let elements = BasisTheoryCardElements()
        _cardElements = StateObject(wrappedValue: elements)
        _viewModel = StateObject(wrappedValue: PaymentSheetViewModel(
            checkout: checkout,
            cardTokenizer: BasisTheoryCardTokenizer(elements: elements),
            walletTokenizer: BasisTheoryApplePayTokenizer(),
            threeDSProvider: Self.makeThreeDSProvider(checkout: checkout),
            applePayMerchantIdentifier: applePayMerchantIdentifier,
            onEvent: onEvent,
            onResult: onResult
        ))
        self.theme = theme
        self.applePayMerchantIdentifier = applePayMerchantIdentifier
        self.locale = checkout.config.locale

        let billing = BillingAddressForm(prefill: checkout.config.billingAddress)
        _billing = State(initialValue: billing)
        _billingExpanded = State(initialValue: billing.startsExpanded)
    }

    /// The 3-D Secure provider. Wired up when the `ThreeDS` package is present; `nil` otherwise
    /// (the SDK builds and runs without 3DS until the dependency is added).
    private static func makeThreeDSProvider(checkout: Paypercut) -> ThreeDSProvider? {
        #if canImport(ThreeDS)
        return BasisTheoryThreeDSProvider(
            authenticationEndpoint: checkout.config.environment.threeDSAuthenticationURL,
            challengeResultEndpoint: checkout.config.environment.threeDSChallengeResultURL,
            merchantKey: checkout.config.publishableKey,
            account: checkout.config.account,
            amount: checkout.config.amount,
            currency: checkout.config.currency,
            currencyScale: checkout.config.currencyScale,
            proceedOnUnavailable: checkout.config.proceedOnThreeDSUnavailable
        )
        #else
        return nil
        #endif
    }

    var body: some View {
        content
            .preferredColorScheme(theme.preferredColorScheme)
            .environment(\.locale, locale.map(Locale.init(identifier:)) ?? .autoupdatingCurrent)
            .task { if case .loading = viewModel.state { await viewModel.load() } }
    }

    /// Localized UI string honoring `config.locale` (falls back to device locale, then English).
    private func t(_ key: String) -> String { Localization.string(key, locale: locale) }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(message):
            messageView(message)
        case .result:
            // Terminal — the host dismisses in its onResult handler.
            Color.clear
        case let .ready(session, elements):
            ready(session, elements)
        }
    }

    // MARK: - Ready

    private func ready(_ session: CheckoutSession, _ elements: ElementsSession) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Apple Pay sits above the method list, with an "or pay with" separator.
                if applePayVisible(elements) {
                    applePaySection(session, elements)
                    OrSeparator(text: t("ppc.orPayWith"), outline: theme.outline)
                }
                if let inlineError = viewModel.inlineError { errorBanner(inlineError) }
                // Skip the email prompt when the customer's email is already known.
                if !viewModel.hasAttachedCustomer { emailField }
                methodList
                // The save-card checkbox sits outside the method-selector box, shown only for the
                // new-card flow.
                if isNewCard && viewModel.showSaveCardCheckbox {
                    SaveCardCheckbox(
                        label: t("ppc.saveMyInfo"),
                        isOn: $saveCard,
                        tint: theme.brand,
                        onSurface: theme.onSurface,
                        font: theme.font(.footnote)
                    )
                }
                payButton(session)
                SheetFooter(locale: locale, brand: theme.brand)
            }
            .padding()
        }
        // Accent drives interactive tint — text-field cursors and links inside the sheet.
        .tint(theme.accent)
        // `theme.surface` is `.clear` unless a `surfaceColor` was set, preserving the transparent default.
        .background(theme.surface)
        .disabled(viewModel.isBusy)
        .overlay { if viewModel.isBusy { busyOverlay } }
    }

    // MARK: - Selection state

    private var showSavedMethods: Bool { !viewModel.savedPaymentMethods.isEmpty }

    /// The default choice: the first saved card, else the first supported method type.
    private var defaultChoice: PaymentChoice {
        if let first = viewModel.savedPaymentMethods.first { return .saved(first.id) }
        return viewModel.methodTypes.first == "blik" ? .blik : .newCard
    }

    private var current: PaymentChoice { choice ?? defaultChoice }
    private var isNewCard: Bool { current == .newCard }
    private var isBlik: Bool { current == .blik }
    private var selectedSavedId: String? { if case let .saved(id) = current { return id }; return nil }

    /// Show explicit radios only when there is more than one thing to pick.
    private var showSelector: Bool {
        showSavedMethods || viewModel.methodTypes.count > 1
    }

    private var canPay: Bool {
        guard !viewModel.isBusy else { return false }
        // When no customer was provided at init the email field is shown, and a valid email is required
        // before paying (it's used for billing + 3-D Secure). Skipped when the email is already known.
        if !viewModel.hasAttachedCustomer && !Self.isValidEmail(email) { return false }
        if isBlik { return blikCode.count == 6 && blikCode.allSatisfy(\.isNumber) }
        if selectedSavedId != nil { return true }
        // New card: cardholder name is required alongside complete card fields.
        guard cardElements.isComplete, !cardholderName.trimmingCharacters(in: .whitespaces).isEmpty else {
            return false
        }
        if viewModel.collectBillingAddress && !billing.isComplete { return false }
        return true
    }

    /// Basic email validation: one `@`, a dotted domain, no whitespace. Used to gate the Pay button
    /// when the sheet collects the buyer's email (no customer attached at init).
    private static func isValidEmail(_ email: String) -> Bool {
        let trimmed = email.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        return trimmed.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    }

    /// The collected billing address, or `nil` when billing isn't being collected.
    private var billingAddress: BillingAddress? {
        guard viewModel.collectBillingAddress else { return nil }
        return billing.address
    }

    // MARK: - Sections

    private var emailField: some View {
        TextField("", text: $email)
            .sheetTextInput(t("ppc.email"), isEmpty: email.isEmpty, theme: theme)
            .textInputAutocapitalization(.never)
            .keyboardType(.emailAddress)
            .padding(.horizontal, 12).frame(height: 48)
            .background(RoundedRectangle(cornerRadius: theme.cornerRadius).stroke(theme.outline))
    }

    /// The unified method list — one radio group inside a bordered container: saved cards first, then
    /// card/BLIK in the session's declared order, with hairline dividers between rows. The selected
    /// method's form renders under its row, inside the same box.
    private var methodList: some View {
        VStack(spacing: 0) {
            ForEach(Array(viewModel.savedPaymentMethods.enumerated()), id: \.element.id) { index, pm in
                if index > 0 { rowDivider }
                savedMethodRow(pm)
            }
            ForEach(Array(viewModel.methodTypes.enumerated()), id: \.element) { index, type in
                if !viewModel.savedPaymentMethods.isEmpty || index > 0 { rowDivider }
                if type == "card" { cardMethod } else if type == "blik" { blikMethod }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.cornerRadius).stroke(theme.outline))
    }

    private var rowDivider: some View { Divider().overlay(theme.outline) }

    private func savedMethodRow(_ pm: CheckoutSession.SavedPaymentMethod) -> some View {
        methodRow(selected: selectedSavedId == pm.id) { choice = .saved(pm.id) } label: {
            HStack(spacing: 10) {
                CardBrandBadge(brand: pm.card?.brand)
                Text("•••• \(pm.card?.last4 ?? "••••")").font(theme.font(.body))
                if let expiry = expiryText(pm.card) {
                    Text(expiry).font(theme.font(.footnote)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder
    private var cardMethod: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showSelector {
                methodRow(selected: isNewCard, systemImage: "creditcard") { choice = .newCard } label: {
                    HStack {
                        Text(t("ppc.payWithCard")).font(theme.font(.body))
                        Spacer()
                        CardBrandBadges()
                    }
                }
            }
            if isNewCard {
                VStack(alignment: .leading, spacing: 12) {
                    // Card-only (no selector): show a "Card details" header with the accepted-brand
                    // badges, matching the Android sheet. With a selector, the "Pay with card" row above
                    // already carries the badges.
                    if !showSelector {
                        HStack {
                            Text(t("ppc.cardDetails")).font(theme.font(.body)).fontWeight(.medium)
                            Spacer()
                            CardBrandBadges()
                        }
                    }
                    CardFormView(elements: cardElements, theme: theme, locale: locale)
                    TextField("", text: $cardholderName)
                        .sheetTextInput(t("ppc.cardholderName"), isEmpty: cardholderName.isEmpty, theme: theme)
                        .textInputAutocapitalization(.words)
                        .textContentType(.name)
                        .padding(.horizontal, 12).frame(height: 48)
                        .background(RoundedRectangle(cornerRadius: theme.cornerRadius).stroke(theme.outline))
                    if viewModel.collectBillingAddress {
                        BillingForm(form: $billing, expanded: $billingExpanded, theme: theme, t: t)
                    }
                }
                .padding(.top, showSelector ? 4 : 12)
                .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder
    private var blikMethod: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showSelector {
                methodRow(selected: isBlik) { choice = .blik } label: {
                    HStack(spacing: 10) {
                        BrandImage(name: "ppc_blik", height: 22)
                        // "BLIK" is a brand name — never localized.
                        Text(verbatim: "BLIK").font(theme.font(.body))
                    }
                }
            }
            if isBlik {
                TextField("", text: $blikCode)
                    .sheetTextInput(t("ppc.blikCode"), isEmpty: blikCode.isEmpty, theme: theme)
                    .keyboardType(.numberPad)
                    .padding(.horizontal, 12).frame(height: 48)
                    .background(RoundedRectangle(cornerRadius: theme.cornerRadius).stroke(theme.outline))
                    .padding(.top, showSelector ? 4 : 12)
                    .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 14)
    }


    private func payButtonLabel(_ session: CheckoutSession) -> String {
        if viewModel.isSetupMode { return t("ppc.saveCard") }
        switch session.submitType {
        case "book": return t("ppc.book")
        case "donate": return t("ppc.donate")
        case "subscribe": return t("ppc.subscribe")
        default: return "\(t("ppc.pay")) \(formattedAmount(session))"
        }
    }

    /// Maps the checkout's submit type to the Apple Pay button style. "pay" / `auto` / absent → the
    /// plain Apple Pay mark.
    private static func applePayButtonType(_ submitType: String?) -> PKPaymentButtonType {
        switch submitType {
        case "book": return .book
        case "donate": return .donate
        case "subscribe": return .subscribe
        default: return .plain
        }
    }

    private func payButton(_ session: CheckoutSession) -> some View {
        Button {
            Task { await dispatchPay() }
        } label: {
            Group {
                if viewModel.isBusy {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(theme.brandContrast)
                        Text(t("ppc.processing"))
                    }
                } else {
                    Text(payButtonLabel(session))
                }
            }
            .font(theme.font(.headline))
            .foregroundStyle(theme.brandContrast)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                RoundedRectangle(cornerRadius: theme.cornerRadius)
                    .fill(theme.brand.opacity(canPay ? 1 : 0.5))
            )
        }
        .buttonStyle(.plain)
        .disabled(!canPay)
    }

    /// The attached customer's email (when the checkout carries one) takes precedence over anything
    /// typed; otherwise the buyer's typed email, or nil.
    private var resolvedEmail: String? {
        viewModel.attachedCustomerEmail ?? (email.isEmpty ? nil : email)
    }

    private func dispatchPay() async {
        if isBlik {
            viewModel.submitBlik(code: blikCode)
        } else if let id = selectedSavedId {
            viewModel.useSavedPaymentMethod(id: id, email: resolvedEmail)
        } else {
            await viewModel.payWithCard(
                email: resolvedEmail,
                name: cardholderName.isEmpty ? nil : cardholderName,
                save: saveCard,
                billing: billingAddress
            )
        }
    }

    /// A selectable radio row: a radio dot, optional leading SF Symbol, and custom content.
    /// Borderless — just the radio + content, with the full row tappable.
    private func methodRow<Label: View>(
        selected: Bool,
        systemImage: String? = nil,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .imageScale(.large)
                    .foregroundStyle(selected ? theme.accent : Color.secondary)
                if let systemImage { Image(systemName: systemImage).foregroundStyle(theme.onSurface) }
                // Let the label own the full remaining width so a trailing element (e.g. the card
                // brand badges) aligns to the right edge. A row without one stays left-aligned.
                label()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func applePaySection(_ session: CheckoutSession, _ elements: ElementsSession) -> some View {
        ApplePayButton(type: Self.applePayButtonType(session.submitType)) { startApplePay(session, elements) }
            .frame(height: 48)
    }

    private func errorBanner(_ message: String) -> some View {
        Text(message)
            .font(.footnote).foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var busyOverlay: some View {
        // Dim + swallow input while busy; the loader itself lives on the Pay button, so the button's
        // spinner is the single progress cue.
        Color.black.opacity(0.15).ignoresSafeArea()
    }

    private func messageView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.secondary)
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Apple Pay

    private func applePayVisible(_ elements: ElementsSession) -> Bool {
        viewModel.applePayConfigured && ApplePayCoordinator.canMakePayments()
    }

    private func startApplePay(_ session: CheckoutSession, _ elements: ElementsSession) {
        guard let merchantIdentifier = applePayMerchantIdentifier else {
            viewModel.log("Apple Pay tapped without a merchant identifier; nothing presented.")
            return
        }
        let request = ApplePayRequestBuilder.makeRequest(
            session: session,
            elements: elements,
            merchantIdentifier: merchantIdentifier,
            collectBillingAddress: viewModel.collectBillingAddress
        )
        viewModel.log("Presenting Apple Pay: merchant=\(request.merchantIdentifier), country=\(request.countryCode), currency=\(request.currencyCode), amount=\(request.paymentSummaryItems.last?.amount ?? 0), networks=\(request.supportedNetworks.map(\.rawValue)), billing=\(!request.requiredBillingContactFields.isEmpty).")
        applePay.present(
            request: request,
            log: { viewModel.log($0) },
            onAuthorize: { data, contact in
                await viewModel.payWithApplePay(
                    applePaymentData: data,
                    email: resolvedEmail,
                    name: ApplePayRequestBuilder.contactName(contact),
                    billing: ApplePayRequestBuilder.billingAddress(from: contact)
                )
            },
            onFinish: { viewModel.log("Apple Pay sheet dismissed.") }
        )
    }

    // MARK: - Formatting

    /// "Expires MM/YYYY" for a saved card, or `nil` when the expiry is absent.
    private func expiryText(_ card: CheckoutSession.SavedPaymentMethod.Card?) -> String? {
        guard let month = card?.expMonth, let year = card?.expYear else { return nil }
        return Localization.string("ppc.cardExpires", locale: locale, String(format: "%02d", month), String(year))
    }

    private func formattedAmount(_ session: CheckoutSession) -> String {
        let value = Double(session.amountTotal) / pow(10.0, Double(session.currency.scale))
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = session.currency.iso
        if let locale { formatter.locale = Locale(identifier: locale) }
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
#endif
