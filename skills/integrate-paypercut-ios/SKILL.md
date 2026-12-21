---
name: integrate-paypercut-ios
description: Integrate Paypercut payments into an iOS app with the Paypercut iOS SDK and its backend confirm. Use when adding Paypercut checkout, card / Apple Pay / BLIK payments, saved cards, subscriptions, or platform (connected account) payments to an iOS app.
---

# Integrate Paypercut — iOS

The SDK is **checkout-less**: the app shows the payment sheet and gets back a payment method (`pm_…`); the app's backend charges it with the secret key. The full reference is the [iOS SDK guide](https://docs.paypercut.io/docs/accept-payments/ios-sdk) and the SDK `README.md` — read the guide before writing code. This skill is the order of work.

## Steps

1. **Map the app.** Find the screen that takes payment and the backend that will confirm it, and where the amount, currency and customer id come from. Done when you can name all of them. If the app has no backend, stop and tell the user one is needed: the secret key lives only on a server.
2. **Choose the flow** from the "Choose your flow" table in the README (one-time payment, save the card, charge later, subscription, add card, platform). Done when `mode`, `customer`, `setup_future_usage` and `account` are decided for every payment entry point.
3. **Install** with Swift Package Manager: `https://github.com/paypercut-oss/paypercut-ios-sdk.git`, latest release. Requires iOS 15+ and SwiftUI. Done when the app builds with `import Paypercut`.
4. **Present the sheet.** Create one `Paypercut(publishableKey:amount:currency:…)` per payment and keep it for the 3-D Secure step. Pass `customer` and `mode` from step 2; pass `account` only for platforms; pass `applePayMerchantIdentifier` only once Apple Pay is set up (README "Apple Pay setup": a separate Merchant ID per mode, each with its payment processing certificate uploaded in the Merchant Dashboard and activated in Apple Developer; pass the one for the current mode). Done when every `PaymentMethodResult` case (`.created`, `.blik`, `.cancelled`, `.failed`) has a branch.
5. **Confirm on the backend**: `POST /v1/payment_intents` with `amount`, `currency`, `payment_method: <pm_…>`, `confirm: true` (plus `customer` / `setup_future_usage` from step 2), authenticated with the secret key. Branch on the Payment Intent `status`:
   - `succeeded` / `requires_capture` → success;
   - `requires_action` with `next_action.use_sdk.sdk == "three_d_secure"` → send `use_sdk.metadata` to the app, run `try await paypercut.handleNextAction(PaypercutThreeDSAction(metadata:))`, send the returned proof back, and re-confirm with it as `payment_method_options.card.three_d_secure`;
   - `requires_payment_method` → declined: show `last_payment_error.message`.

   Done when every status has a branch.
6. **Verify** with the [test cards](https://docs.paypercut.io/docs/testing/test-cards). Done when a frictionless card reaches `succeeded`, a challenge card completes 3-D Secure and succeeds, and a declined card shows its message.

## Rules

- The publishable key (`pk_…`) goes in the app; the secret key (`sk_…`) stays on the backend.
- Platforms: the SDK gets the platform's publishable key plus `account`; every backend call for that payment sends the platform secret key plus the `Paypercut-Account` header.
- Buyers see `last_payment_error.message`; keep raw processor diagnostics out of the UI.
- Keep `enableLogging` off in production builds.
