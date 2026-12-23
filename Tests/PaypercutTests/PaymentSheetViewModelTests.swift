import XCTest
@testable import Paypercut

@MainActor
final class PaymentSheetViewModelTests: XCTestCase {

    private final class Recorder {
        var events: [PaypercutEvent] = []
        var results: [PaymentMethodResult] = []
    }

    /// Default routing: the session is synthesized from config (no checkout fetch), so only the
    /// elements session, confirmation sessions and payment_methods are served.
    private func defaultHandler(
        createId: String = "pm_new",
        elementsStatus: Int = 200,
        nativeElements: (status: Int, body: Data) = (200, TestJSON.nativeElements()),
        onCreate: (() -> Void)? = nil
    ) -> (URLRequest) -> (Int, Data) {
        { request in
            let path = request.url?.path ?? ""
            if request.isNativeElementsSession { return nativeElements }
            switch path {
            case "/v1/elements/sessions":
                return (elementsStatus, elementsStatus == 200 ? TestJSON.elements : Data("{}".utf8))
            case "/v1/payment_methods":
                onCreate?()
                return (201, TestJSON.paymentMethod(id: createId))
            case let path where path.hasPrefix("/v1/confirmation_sessions"):
                return (200, TestJSON.confirmationSession)
            default:
                return (404, Data("{}".utf8))
            }
        }
    }

    /// A loaded view-model over a headless config — used by the save-card visibility tests.
    private func loadedViewModel(mode: PaymentMode = .payment, allowSaveCard: Bool = false) async -> PaymentSheetViewModel {
        let config = PaypercutConfig(
            publishableKey: "pk_test_1", amount: 4200, currency: "PLN",
            mode: mode, paymentMethodTypes: ["card"], allowSaveCard: allowSaveCard, environment: .customHosts
        )
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(config: config, handler: defaultHandler()), recorder: Recorder())
        await vm.load()
        return vm
    }

    private func makeViewModel(
        checkout: Paypercut,
        recorder: Recorder,
        walletTokenizer: WalletTokenizer? = nil,
        applePayMerchantIdentifier: String? = TestJSON.applePayMerchantId,
        cardTokenizer: CardTokenizer = FakeCardTokenizer()
    ) -> PaymentSheetViewModel {
        PaymentSheetViewModel(
            checkout: checkout,
            cardTokenizer: cardTokenizer,
            walletTokenizer: walletTokenizer,
            applePayMerchantIdentifier: applePayMerchantIdentifier,
            onEvent: { recorder.events.append($0) },
            onResult: { recorder.results.append($0) }
        )
    }

    func testLoadReachesReady() async {
        let recorder = Recorder()
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(handler: defaultHandler()), recorder: recorder)
        await vm.load()

        guard case .ready = vm.state else { return XCTFail("expected .ready, got \(vm.state)") }
        XCTAssertEqual(vm.savedPaymentMethods.first?.id, "pm_saved")
        XCTAssertTrue(vm.blikEnabled)
        XCTAssertTrue(recorder.events.contains { if case .loaded = $0 { return true }; return false })
    }

    func testPayWithCardCreatesPaymentMethodAndEmits() async {
        let recorder = Recorder()
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(handler: defaultHandler(createId: "pm_new")), recorder: recorder)
        await vm.load()
        await vm.payWithCard(email: "buyer@example.com")

        XCTAssertFalse(vm.isBusy)
        guard case let .created(pm)? = recorder.results.last else { return XCTFail("expected .created") }
        XCTAssertEqual(pm.paymentMethodId, "pm_new")
        XCTAssertNil(pm.wallet)
        XCTAssertEqual(pm.billingEmail, "buyer@example.com")
        XCTAssertTrue(recorder.events.contains { if case .processing = $0 { return true }; return false })
        XCTAssertTrue(recorder.events.contains { if case .paymentMethodCreated = $0 { return true }; return false })
    }

    func testApplePayEmitsWalletMethod() async {
        let recorder = Recorder()
        let vm = makeViewModel(
            checkout: StubURLProtocol.makeCheckout(handler: defaultHandler(createId: "pm_ap")),
            recorder: recorder,
            walletTokenizer: FakeWalletTokenizer()
        )
        await vm.load()
        XCTAssertTrue(vm.applePayConfigured)
        await vm.payWithApplePay(applePaymentData: Data("{}".utf8), email: nil)

        guard case let .created(pm)? = recorder.results.last else { return XCTFail("expected .created") }
        XCTAssertEqual(pm.paymentMethodId, "pm_ap")
        XCTAssertEqual(pm.wallet, "apple_pay")
    }

    func testSavedPaymentMethodEmitsExistingIdWithoutCreate() async {
        let recorder = Recorder()
        var created = false
        let checkout = StubURLProtocol.makeCheckout(handler: defaultHandler(onCreate: { created = true }))
        let vm = makeViewModel(checkout: checkout, recorder: recorder)
        await vm.load()
        vm.useSavedPaymentMethod(id: "pm_saved", email: nil)

        guard case let .created(pm)? = recorder.results.last else { return XCTFail("expected .created") }
        XCTAssertEqual(pm.paymentMethodId, "pm_saved")
        XCTAssertFalse(created, "saved card must not hit POST /payment_methods")
    }

    func testSubmitBlikEmitsCode() async {
        let recorder = Recorder()
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(handler: defaultHandler()), recorder: recorder)
        await vm.load()
        vm.submitBlik(code: "123456")

        guard case let .blik(code)? = recorder.results.last else { return XCTFail("expected .blik") }
        XCTAssertEqual(code, "123456")
        XCTAssertTrue(recorder.events.contains { if case .blikCodeEntered = $0 { return true }; return false })
    }

    func testCancelEmitsCancelled() {
        let recorder = Recorder()
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(handler: defaultHandler()), recorder: recorder)
        vm.cancel()
        guard case .cancelled? = recorder.results.last else { return XCTFail("expected .cancelled") }
    }

    func testCardTokenizeFailureSetsInlineErrorAndStaysReady() async {
        let recorder = Recorder()
        let tokenizer = FakeCardTokenizer(error: PaypercutError.api(code: "card_declined", serverMessage: "Your card was declined.", httpStatus: 402))
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(handler: defaultHandler()), recorder: recorder, cardTokenizer: tokenizer)
        await vm.load()
        await vm.payWithCard(email: nil)

        XCTAssertEqual(vm.inlineError, "Your card was declined. Please try again.", "a code with a preset shows the preset, not the API text")
        XCTAssertFalse(vm.isBusy)
        guard case .ready = vm.state else { return XCTFail("should remain .ready after a payment error") }
        XCTAssertTrue(recorder.results.isEmpty, "a failed attempt must not emit a terminal result")
    }

    func testSaveCardTokenizesAsReusable() async {
        final class ModeCapturingTokenizer: CardTokenizer {
            var lastModeIsSetup: Bool?
            func tokenizeCard(btPublicKey: String, mode: TokenizationMode) async throws -> TokenizedCard {
                if case .setup = mode { lastModeIsSetup = true } else { lastModeIsSetup = false }
                return TokenizedCard(brand: "visa", last4: "4242", tokenId: "tok")
            }
        }
        let tokenizer = ModeCapturingTokenizer()
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(handler: defaultHandler()), recorder: Recorder(), cardTokenizer: tokenizer)
        await vm.load()
        await vm.payWithCard(email: nil, name: nil, save: true)

        // "Save card" must mint a reusable token (setup path), not a single-use token intent.
        XCTAssertEqual(tokenizer.lastModeIsSetup, true)
    }

    // MARK: - Save-card checkbox visibility

    func testSaveCheckboxShownInPaymentModeWhenAllowed() async {
        let vm = await loadedViewModel(mode: .payment, allowSaveCard: true)
        XCTAssertTrue(vm.showSaveCardCheckbox)
    }

    func testSaveCheckboxHiddenWhenNotAllowed() async {
        let vm = await loadedViewModel(mode: .payment, allowSaveCard: false)
        XCTAssertFalse(vm.showSaveCardCheckbox)
    }

    func testSaveCheckboxHiddenInSetupModeEvenWhenAllowed() async {
        let vm = await loadedViewModel(mode: .setup, allowSaveCard: true)
        XCTAssertFalse(vm.showSaveCardCheckbox)
    }

    func testSaveCheckboxHiddenInSubscriptionMode() async {
        let vm = await loadedViewModel(mode: .subscription, allowSaveCard: true)
        XCTAssertFalse(vm.showSaveCardCheckbox)
    }

    func testSaveOptInSurfacesInResultAndEvent() async {
        let recorder = Recorder()
        let config = PaypercutConfig(
            publishableKey: "pk_test_1", amount: 4200, currency: "PLN", allowSaveCard: true, environment: .customHosts
        )
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(config: config, handler: defaultHandler()), recorder: recorder)
        await vm.load()
        await vm.payWithCard(email: nil, name: "Jane", save: true)

        guard case let .created(pm)? = recorder.results.last else { return XCTFail("expected .created") }
        XCTAssertTrue(pm.saveForFutureUse, "the buyer's opt-in must reach the result")
        let eventSawSave = recorder.events.contains {
            if case let .paymentMethodCreated(_, _, _, save) = $0 { return save }
            return false
        }
        XCTAssertTrue(eventSawSave, "the buyer's opt-in must reach the event")
    }

    func testNoSaveOptInSurfacesFalse() async {
        let recorder = Recorder()
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(handler: defaultHandler()), recorder: recorder)
        await vm.load()
        await vm.payWithCard(email: nil, name: "Jane", save: false)

        guard case let .created(pm)? = recorder.results.last else { return XCTFail("expected .created") }
        XCTAssertFalse(pm.saveForFutureUse)
    }

    func testEmptyServerMessageUsesLocalizedPreset() async {
        let recorder = Recorder()
        // No server message + a known code → the localized preset (Polish, vetted translation).
        let tokenizer = FakeCardTokenizer(error: PaypercutError.api(code: "authentication_failed", serverMessage: "", httpStatus: 402))
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(locale: "pl", handler: defaultHandler()), recorder: recorder, cardTokenizer: tokenizer)
        await vm.load()
        await vm.payWithCard(email: nil)

        XCTAssertEqual(vm.inlineError, "Twój bank nie zdołał zweryfikować tej karty. Spróbuj ponownie lub użyj innej karty.")
    }

    func testPresetWithoutVettedTranslationFallsBackToEnglish() async {
        let recorder = Recorder()
        // card_declined has a preset but no vetted translation → English fallback even under pl.
        let tokenizer = FakeCardTokenizer(error: PaypercutError.api(code: "card_declined", serverMessage: "", httpStatus: 402))
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(locale: "pl", handler: defaultHandler()), recorder: recorder, cardTokenizer: tokenizer)
        await vm.load()
        await vm.payWithCard(email: nil)

        XCTAssertEqual(vm.inlineError, "Your card was declined. Please try again.")
    }

    // MARK: - Headless (checkout-less) mode

    func testHeadlessLoadsSynthesizedSessionWithoutCheckoutFetch() async {
        let recorder = Recorder()
        var checkoutFetched = false
        let handler: (URLRequest) -> (Int, Data) = { request in
            let path = request.url?.path ?? ""
            switch path {
            case "/v1/elements/sessions": return (200, TestJSON.elements)
            case "/v1/payment_methods": return (201, TestJSON.paymentMethod(id: "pm_headless"))
            case let path where path.hasPrefix("/v1/confirmation_sessions"): return (200, TestJSON.confirmationSession)
            default:
                if path.hasPrefix("/api/checkouts") { checkoutFetched = true }
                return (404, Data("{}".utf8))
            }
        }
        let config = PaypercutConfig(
            publishableKey: "pk_test_1",
            amount: 4200,
            currency: "PLN",
            paymentMethodTypes: ["card", "blik"],
            savedPaymentMethods: [
                SavedPaymentMethodInput(id: "pm_saved", brand: "visa", last4: "1234", expMonth: 10, expYear: 2031)
            ],
            environment: .customHosts
        )
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(config: config, handler: handler), recorder: recorder)
        await vm.load()

        XCTAssertFalse(checkoutFetched, "headless mode must not call /api/checkouts")
        guard case .ready = vm.state else { return XCTFail("expected .ready, got \(vm.state)") }
        XCTAssertEqual(vm.methodTypes, ["card", "blik"])
        XCTAssertEqual(vm.savedPaymentMethods.first?.id, "pm_saved")

        await vm.payWithCard(email: "buyer@example.com")
        guard case let .created(pm)? = recorder.results.last else { return XCTFail("expected .created") }
        XCTAssertEqual(pm.paymentMethodId, "pm_headless")
    }

    func testLoadFailureSetsFailedState() async {
        let recorder = Recorder()
        let vm = makeViewModel(checkout: StubURLProtocol.makeCheckout(handler: defaultHandler(elementsStatus: 500)), recorder: recorder)
        await vm.load()
        guard case let .result(.failed(shown)) = vm.state else { return XCTFail("expected the sheet to finish with .failed, got \(vm.state)") }
        guard case let .failed(message)? = recorder.results.last else { return XCTFail("expected a .failed result") }
        XCTAssertEqual(message, shown)
        XCTAssertEqual(recorder.results.count, 1)
        guard case let .error(_, eventMessage)? = recorder.events.last else { return XCTFail("expected the .error event") }
        XCTAssertEqual(eventMessage, message)
    }

    func testUnreadableLoadResponseShowsGenericMessage() async {
        let recorder = Recorder()
        let checkout = StubURLProtocol.makeCheckout { _ in (200, Data("not json".utf8)) }
        let vm = makeViewModel(checkout: checkout, recorder: recorder)
        await vm.load()
        guard case let .result(.failed(message)) = vm.state else { return XCTFail("expected .failed, got \(vm.state)") }
        XCTAssertEqual(message, "Something went wrong. Please try again.\nRef: invalid_response")
    }

    // MARK: - saveForFutureUse

    private func loadedForSave(mode: PaymentMode, recorder: Recorder) async -> PaymentSheetViewModel {
        let config = PaypercutConfig(
            publishableKey: "pk_test_1", amount: mode == .setup ? 0 : 4200, currency: "PLN",
            mode: mode, paymentMethodTypes: ["card"], allowSaveCard: true, environment: .customHosts
        )
        let vm = makeViewModel(
            checkout: StubURLProtocol.makeCheckout(config: config, handler: defaultHandler()),
            recorder: recorder,
            walletTokenizer: FakeWalletTokenizer()
        )
        await vm.load()
        return vm
    }

    private func assertSaveForFutureUse(_ expected: Bool, _ recorder: Recorder, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .created(pm)? = recorder.results.last else { return XCTFail("expected .created", file: file, line: line) }
        XCTAssertEqual(pm.saveForFutureUse, expected, "result", file: file, line: line)
        let eventValue = recorder.events.compactMap { event -> Bool? in
            if case let .paymentMethodCreated(_, _, _, save) = event { return save }
            return nil
        }.last
        XCTAssertEqual(eventValue, expected, "event", file: file, line: line)
    }

    private func assertCardAlwaysSaves(in mode: PaymentMode, file: StaticString = #filePath, line: UInt = #line) async {
        let recorder = Recorder()
        let vm = await loadedForSave(mode: mode, recorder: recorder)
        await vm.payWithCard(email: "buyer@example.com", save: false)
        assertSaveForFutureUse(true, recorder, file: file, line: line)
    }

    private func assertApplePayAlwaysSaves(in mode: PaymentMode, file: StaticString = #filePath, line: UInt = #line) async {
        let recorder = Recorder()
        let vm = await loadedForSave(mode: mode, recorder: recorder)
        XCTAssertTrue(vm.applePayConfigured, file: file, line: line)
        await vm.payWithApplePay(applePaymentData: Data("{}".utf8), email: nil)
        assertSaveForFutureUse(true, recorder, file: file, line: line)
    }

    private func assertSavedCardAlwaysSaves(in mode: PaymentMode, file: StaticString = #filePath, line: UInt = #line) async {
        let recorder = Recorder()
        let vm = await loadedForSave(mode: mode, recorder: recorder)
        vm.useSavedPaymentMethod(id: "pm_saved", email: nil)
        assertSaveForFutureUse(true, recorder, file: file, line: line)
    }

    func testModesThatSaveTheCard() {
        XCTAssertFalse(PaymentMode.payment.savesCardForFutureUse)
        XCTAssertTrue(PaymentMode.setup.savesCardForFutureUse)
        XCTAssertTrue(PaymentMode.subscription.savesCardForFutureUse)
    }

    func testSetupModeCardAlwaysSavesEvenWhenUnticked() async { await assertCardAlwaysSaves(in: .setup) }
    func testSetupModeApplePayAlwaysSaves() async { await assertApplePayAlwaysSaves(in: .setup) }
    func testSetupModeSavedCardAlwaysSaves() async { await assertSavedCardAlwaysSaves(in: .setup) }

    func testSubscriptionModeCardAlwaysSavesWithCheckboxHidden() async {
        let recorder = Recorder()
        let vm = await loadedForSave(mode: .subscription, recorder: recorder)
        XCTAssertFalse(vm.showSaveCardCheckbox)
        await assertCardAlwaysSaves(in: .subscription)
    }

    func testSubscriptionModeApplePayAlwaysSaves() async { await assertApplePayAlwaysSaves(in: .subscription) }

    func testSubscriptionModeSavedCardAlwaysSaves() async { await assertSavedCardAlwaysSaves(in: .subscription) }

    func testPaymentModeCardMirrorsTickedCheckbox() async {
        let recorder = Recorder()
        let vm = await loadedForSave(mode: .payment, recorder: recorder)
        await vm.payWithCard(email: "buyer@example.com", save: true)
        assertSaveForFutureUse(true, recorder)
    }

    func testPaymentModeCardMirrorsUntickedCheckbox() async {
        let recorder = Recorder()
        let vm = await loadedForSave(mode: .payment, recorder: recorder)
        await vm.payWithCard(email: "buyer@example.com", save: false)
        assertSaveForFutureUse(false, recorder)
    }

    func testPaymentModeWalletAndSavedCardDoNotSave() async {
        let recorder = Recorder()
        let vm = await loadedForSave(mode: .payment, recorder: recorder)
        await vm.payWithApplePay(applePaymentData: Data("{}".utf8), email: nil)
        assertSaveForFutureUse(false, recorder)
        let savedRecorder = Recorder()
        let savedVm = await loadedForSave(mode: .payment, recorder: savedRecorder)
        savedVm.useSavedPaymentMethod(id: "pm_saved", email: nil)
        assertSaveForFutureUse(false, savedRecorder)
    }
}
