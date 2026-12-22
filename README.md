# Paypercut Checkout — iOS SDK

A drop-in native iOS payment sheet — **card, Apple Pay, and saved cards** — that returns a **payment method** for you to charge.

The SDK is **checkout-less**: you supply the transaction context (publishable key + amount + currency) directly — no checkout session to create first. It collects payment details, tokenizes the card into Paypercut's PCI-compliant vault on-device, and hands you back a payment method id (`pm_…`). Your backend then confirms the payment with it. Card data **never passes through your app or your servers**.

---

## Installation

Add the package in Xcode (**File ▸ Add Package Dependencies…**) or in your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/paypercut-oss/paypercut-ios-sdk.git", from: "2.0.4"),
],
targets: [
    .target(
        name: "YourApp",
        dependencies: [
            .product(name: "Paypercut", package: "paypercut-ios-sdk"),
        ]
    ),
]
```

The on-device tokenization dependency (Paypercut's PCI-compliant vault) is resolved transitively — you don't add it yourself.

**Requirements:** iOS 15+, SwiftUI.

---

## Quick start

The integration is two steps:

1. **Show the payment sheet** with your publishable key and the amount / currency.
2. **On success, confirm the payment on your backend** using the returned payment method id.

```swift
import SwiftUI
import Paypercut

struct CheckoutScreen: View {
    @State private var paypercut = Paypercut(
        publishableKey: "pk_test_…",   // your Paypercut publishable key
        amount: 2500,                  // total in minor units (2500 = €25.00)
        currency: "EUR",
        applePayMerchantIdentifier: "merchant.com.yourcompany.yourapp"  // omit to hide Apple Pay
    )

    var body: some View {
        paypercut.paymentSheet { result in
            switch result {
            case let .created(pm):        confirmOnYourBackend(pm.paymentMethodId)
            case let .blik(code):         confirmBlikOnYourBackend(code)
            case .cancelled:              dismiss()
            case let .failed(message):    showError(message)
            }
        }
    }
}
```

The sheet renders the enabled methods, collects the details, and returns a payment method. **Charging it is a call from your backend** — confirm the `pm_…` with your secret key:

```bash
# Your backend — create and confirm a Payment Intent with the pm_… from the app
curl https://api.paypercut.io/v1/payment_intents \
  -H "Authorization: Bearer sk_test_…" \
  -H "Content-Type: application/json" \
  -d '{
    "amount": 2500,
    "currency": "EUR",
    "payment_method": "pm_…",
    "confirm": true
  }'
```

Then act on the Payment Intent's `status`:

- `succeeded` (or `requires_capture`) — show success.
- `requires_action` with a `use_sdk` next action — run [Re-running 3-D Secure](#re-running-3-d-secure), then re-confirm.
- `requires_payment_method` — the card was declined; show `last_payment_error.message` (see [Handling the confirm result](#handling-the-confirm-result)).

Keep the secret key on your backend only — never ship it in the app. Test the whole loop with the [test cards](https://docs.paypercut.io/docs/testing/test-cards).

---

## Choose your flow

Pick the row that matches what your app needs; every flow uses the same sheet and the same backend confirm.

| Your app needs to… | SDK `mode` | SDK `customer` | Your backend's Payment Intent | SDK `account` |
|---|---|---|---|---|
| Take a one-time payment | `.payment` | optional | `amount`, `currency`, `payment_method`, `confirm: true` | omit |
| Take a payment and let the buyer save the card | `.payment` | required | add `customer`; add `setup_future_usage: "on_session"` when `saveForFutureUse` is `true` | omit |
| Save a card now to charge later without the buyer present | `.payment` | required | add `customer` and `setup_future_usage: "off_session"` | omit |
| Collect a card for a subscription | `.subscription` | required | create the subscription with the `pm_…` and customer — see [Subscriptions](https://docs.paypercut.io/docs/subscriptions/choose-a-flow) | omit |
| Add a card without a payment | `.setup` | required | not saved on its own yet — see [Saving a card for later](#saving-a-card-for-later-setup-mode) | omit |
| Do any of the above for a connected account (platforms) | as above | as above | same calls with your platform secret key and the `Paypercut-Account` header | the connected account ID |

The card is saved to the customer only after a payment with `setup_future_usage` succeeds. For platforms, see [Connected accounts](#connected-accounts).

---

## Integrate with an AI coding assistant

This repository ships an agent skill, [`skills/integrate-paypercut-ios`](skills/integrate-paypercut-ios/SKILL.md), that walks a coding assistant through the integration in order: map the app, choose the flow, install, present the sheet, confirm on the backend, verify with test cards. Copy the folder into your app's repository — `.claude/skills/` for Claude Code, `.agents/skills/` for Cursor and Codex — then ask the assistant to integrate Paypercut payments.

---

## Configuration

`Paypercut` — only `publishableKey`, `amount`, and `currency` are required:

| Parameter | Type | Default | Description |
|---|---|---|---|
| `publishableKey` | `String` | required | Your Paypercut publishable key (`pk_test_…` / `pk_live_…`) — resolves your account |
| `account` | `String?` | `nil` | Connected account to act on when a platform key operates on behalf of one of its accounts. See [Connected accounts](#connected-accounts) |
| `amount` | `Int` | required | Transaction total in **minor units** (e.g. `2500` = €25.00; `0` for a `setup`-mode card save) |
| `currency` | `String` | required | ISO 4217 code (e.g. `"EUR"`, `"PLN"`) |
| `currencyScale` | `Int` | `2` | Minor-unit exponent for the currency (2 for EUR/USD, 0 for JPY) |
| `mode` | `PaymentMode` | `.payment` | `.payment` to charge now, `.setup` to save a card for later (see [Saving a card for later](#saving-a-card-for-later-setup-mode)) |
| `submitType` | `SubmitType` | `.auto` | Pay-button verb: `.auto`/`.pay` → "Pay <amount>"; `.book`/`.donate`/`.subscribe` → the bare verb. Ignored in `.setup` mode, where the button always reads "Save card" |
| `paymentMethodTypes` | `[String]` | `["card"]` | Which methods to render (e.g. `["card"]`, `["card", "blik"]`). Wallets are gated by device + account, not this list |
| `savedPaymentMethods` | `[SavedPaymentMethodInput]` | `[]` | Saved cards to offer for one-tap reuse (fetch them server-to-server). Rendered only when non-empty |
| `allowSaveCard` | `Bool` | `true` | Show the "save card" checkbox on the card form in `payment` mode. `setup` and `subscription` always save the card, so it is never shown there |
| `billingAddressCollection` | `BillingAddressCollection` | `.auto` | Whether the card form collects a billing address. `.auto` collects it only when a `billingAddress` prefill is supplied; `.required` always collects it. Wallets (Apple Pay) request billing under the same rule |
| `billingAddress` | `BillingAddress?` | `nil` | Pre-fill the billing address. With `.auto` this is also what turns billing collection on; a complete prefill renders collapsed to a summary (expandable); an incomplete one starts expanded with the missing fields flagged |
| `customerEmail` | `String?` | `nil` | A known buyer email. When set, the sheet hides its email field and uses it for billing + 3-D Secure |
| `customer` | `String?` | `nil` | A known customer id (`01…`), when you've selected one. Attributes the payment method to that customer |
| `locale` | `String?` | device locale | BCP-47 tag controlling the sheet's language (e.g. `"pl"`, `"de"`) |
| `appearance` | `Appearance` | default | Branding overrides (below) |
| `applePayMerchantIdentifier` | `String?` | `nil` | Your Apple Pay merchant id (`merchant.…`). Omit to hide Apple Pay. See *Apple Pay setup* |
| `enableLogging` | `Bool` | `false` | Verbose logging for development only — never enable in production |
| `proceedOnThreeDSUnavailable` | `Bool` | `false` | When 3-D Secure comes back `unavailable`, or the card's 3-D Secure version can't run in the app (versions below 2.2.0), proceed with the payment (no liability shift) instead of failing. Defaults to fail-closed |

### Connected accounts

If you run a platform on Paypercut Connect, you can present the sheet for one of your connected accounts. Initialize the SDK with **your platform's publishable key** and the **connected account ID**:

```swift
let paypercut = Paypercut(
    publishableKey: "pk_test_…",               // your platform's publishable key
    account: "01HD7M6DRKZ4Q4QEVWJB0RC1S6",     // the connected account
    amount: 2500,
    currency: "EUR"
)
```

- **One account per instance.** The account is fixed for the life of the `Paypercut` instance — the payment sheet and `handleNextAction` both use it. To take a payment for another connected account, create a new instance.
- **Accepted values.** Surrounding whitespace is removed. The ID must contain only printable ASCII characters; any other value stops the app with a precondition failure (`account must contain only printable ASCII characters`) when you create the instance. If you build a `PaypercutConfig` yourself, pass the ID already trimmed — surrounding whitespace fails with `account must not have surrounding whitespace`. Paypercut validates that the account exists and that your platform can act for it.
- **Omit `account`** to take payments for the account that owns the publishable key.
- **Your backend uses the same account.** Send the `Paypercut-Account` header with the connected account ID, together with your platform secret key, on every backend call for the payment: creating and confirming the Payment Intent, and reading the customer and its saved cards. Customers and saved cards belong to the connected account.

If the payment session returned for the key and account does not belong to the requested account, the sheet fails to load with the error code `account_mismatch`, and `handleNextAction` throws it. The SDK never falls back to your platform's own account.

### Appearance

```swift
let paypercut = Paypercut(
    publishableKey: "pk_test_…",
    amount: 2500,
    currency: "EUR",
    appearance: Appearance(
        theme: .system,                  // .system | .light | .dark
        brandColor: 0xFF6366F1,           // ARGB — CTA / brand colour (Pay button)
        brandColorContrast: 0xFF021A1B,   // ARGB — content on the brand (e.g. Pay button label)
        accentColor: 0xFF6366F1,          // ARGB — interactive accent (selected radio, link, cursor)
        accentColorContrast: 0xFF021A1B,  // ARGB — content on the accent
        borderRadius: 12,                 // points — inputs & buttons
        fontFamily: "Inter",              // any font family bundled in your app; nil = system font
        surfaceColor: 0xFFFFFFFF,          // ARGB — sheet background fill; nil = transparent (host bg)
        onSurfaceColor: 0xFF021A1B,        // ARGB — primary text in the sheet; nil = system primary
        outlineColor: 0x33021A1B           // ARGB — card-field borders & dividers; nil = default hairline
    )
)
```

All three of the last row are **optional** and default to `nil`. When `surfaceColor` is `nil` the sheet
stays transparent and sits on the host app's background (the current behaviour); `onSurfaceColor` and
`outlineColor` fall back to the system primary text colour and the default hairline respectively.

### Full example — every option

Only `publishableKey`, `amount`, and `currency` are required; everything below is optional with
sensible defaults (`Appearance()` renders Paypercut's own theme).

```swift
import Paypercut

let paypercut = Paypercut(
    publishableKey: "pk_live_…",                 // required — your Paypercut publishable key
    account: "acc_…",                            // optional connected account (platforms only)
    amount: 2500,                                // required — total in minor units
    currency: "EUR",                             // required — ISO 4217
    currencyScale: 2,                            // minor-unit exponent (default 2)
    mode: .payment,                             // .payment | .setup | .subscription (default .payment)
    submitType: .auto,                          // .auto | .pay | .book | .donate | .subscribe (default .auto)
    paymentMethodTypes: ["card", "blik"],        // methods to render      (default ["card"])
    savedPaymentMethods: [                        // saved cards to offer (fetched server-to-server)
        SavedPaymentMethodInput(id: "pm_123…", brand: "visa", last4: "4242", expMonth: 12, expYear: 2028),
    ],
    allowSaveCard: true,                         // show the "save card" checkbox (default true)
    billingAddressCollection: .auto,             // .auto | .required (default .auto)
    billingAddress: BillingAddress(              // optional pre-fill; with .auto this turns billing on
        line1: "1 Test Street", city: "Warsaw", postalCode: "00-001", country: "PL"
    ),
    customerEmail: "buyer@example.com",          // hides the email field; used for billing + 3DS
    customer: "01ABCDEF…",                        // optional known customer id
    locale: "de",                                // BCP-47 tag; nil = device locale
    appearance: Appearance(
        theme: .system,
        brandColor:          0xFF6366F1,
        brandColorContrast:  0xFFFFFFFF,
        accentColor:         0xFF10B981,
        accentColorContrast: 0xFF021A1B,
        borderRadius: 12,
        fontFamily: "Inter",
        surfaceColor: 0xFFFFFFFF,        // nil = transparent (sheet sits on the host background)
        onSurfaceColor: 0xFF021A1B,      // nil = system primary text
        outlineColor: 0x33021A1B         // nil = default hairline for borders & dividers
    ),
    applePayMerchantIdentifier: "merchant.com.yourco.app",  // nil hides Apple Pay
    enableLogging: true,                         // dev only — never in production
    proceedOnThreeDSUnavailable: false           // proceed vs fail when 3DS is unavailable (default false)
)

paypercut.paymentSheet(
    applePayMerchantIdentifier: "merchant.com.yourco.app",  // optional — overrides the init value
    onEvent: { event in
        // .loaded | .processing | .paymentMethodCreated | .blikCodeEntered | .error
    },
    onResult: { result in
        switch result {
        case let .created(pm):     confirmOnYourBackend(pm.paymentMethodId)
        case let .blik(code):      confirmBlikOnYourBackend(code)
        case .cancelled:           dismiss()
        case let .failed(message): showError(message)
        }
    }
)
```

---

## Handling the result

`onResult` gives you one terminal outcome:

```swift
paypercut.paymentSheet { result in
    switch result {
    case let .created(pm):
        // pm.paymentMethodId  — pass this to your backend to charge the payment
        // pm.type             — "card"
        // pm.wallet           — "apple_pay", or nil for a manual / saved card
        // pm.billingEmail     — buyer email captured on the sheet, if any
        // pm.saveForFutureUse — save the card for future payments (always true in setup and subscription mode)
        // pm.billingDetails   — name / email / billing address collected on the sheet (or from Apple Pay)
        confirmOnYourBackend(pm.paymentMethodId)
    case let .blik(code):
        // BLIK: not a reusable payment method — your backend confirms the payment with this
        // code and polls the status. Codes are single-use and expire (~2 min), so confirm promptly.
        confirmBlikOnYourBackend(code)
    case .cancelled:
        break // buyer dismissed the sheet
    case let .failed(message):
        showError(message) // message is safe to show to the buyer
    }
}
```

`.failed` is returned when the sheet **cannot load** (for example the session request fails), so no payment can be taken. The sheet **finishes**, like `.created` and `.cancelled`, and shows nothing more: handle `.failed` by dismissing the sheet and showing `message` (safe for the buyer) in your own UI. A payment attempt that fails while the sheet is open does **not** end the sheet: it emits an `.error` event, shows the reason inline and lets the buyer try again.

For a card / Apple Pay / saved card you get a **payment method** — your backend charges it. For **BLIK** you get the entered **code** — your backend confirms the payment with it and polls for the result. Either way, the SDK does not move money.

When `pm.saveForFutureUse` is `true`, your backend saves the card when it confirms the payment — see [Save a card for future payments](#save-a-card-for-future-payments). Forward `pm.billingDetails` (name / email / address) as `billing_details` so the payment carries the collected address.

### Lifecycle events (optional)

Pass `onEvent` for analytics / logging. It's observational and never required — the sheet shows its own UI:

```swift
paypercut.paymentSheet(
    onEvent: { event in
        switch event {
        case .loaded:                                       break
        case .processing:                                   break // a payment method is being produced
        case let .paymentMethodCreated(id, type, wallet, saveForFutureUse): break
        case let .blikCodeEntered(code):                    break
        case let .error(code, message):                     break
        }
    }
) { result in /* … */ }
```

`.processing` brackets the "we're working" window — from when tokenization begins (or Apple Pay returns its token) until the terminal `.paymentMethodCreated` or `.error`. The sheet already blocks its own inputs while busy, so reacting to it is optional. It is **not** emitted for saved cards or BLIK, which resolve instantly.

These events cover the *sheet* only. The server-driven 3-D Secure retrigger is a separate, direct call that doesn't flow through `onEvent` — see [Re-running 3-D Secure](#re-running-3-d-secure).

### Error codes

The `.error` event (and `.failed` result) carries a `code` and a buyer-safe `message`. The `message` is safe to show; the `code` tells you (and us) **which stage** failed, so you can quote it back to us when reporting an issue:

| `code` | Stage | Meaning |
|---|---|---|
| `account_mismatch` | Loading the sheet, or `handleNextAction` | The payment session belongs to a different account than the `account` you configured. |
| `tokenization_failed` | On-device tokenization | The card or wallet token couldn't be secured into the vault. |
| `threeds_authentication_failed` | 3-D Secure (in-sheet) | The issuer declined authentication, or the buyer failed / cancelled the challenge. |
| `threeds_unavailable` | 3-D Secure (in-sheet), or `handleNextAction` | 3-D Secure couldn't be started on this device for this card. The payment stops; the buyer can try another payment method. When the card's 3-D Secure version can't run in the app (below 2.2.0), the buyer is asked to use another card; with `proceedOnThreeDSUnavailable` the sheet continues without 3-D Secure instead. |
| `card_declined`, `session_expired`, `payment_method_unavailable`, `wallet_not_available`, … | Starting the payment, or payment-method create | The Paypercut API rejected the call (for example an unknown `customer`); the code is the API's own error code. |
| `nil` | Network / parsing | A transport or decode failure. |

The buyer sees a translated message for the codes that have one (for example `card_declined`, `threeds_authentication_failed`, `threeds_unavailable`, `session_expired`). Any other error shows a generic message followed by a reference line — the code, and the API request id when there is one:

```
Something went wrong. Please try again.
Ref: invalid_request · req_…
```

The reference is `network` for a connection failure. API and provider error text is never shown to the buyer.

#### Error details for your logs

`paypercut.lastError` holds the most recent error the sheet showed, with the technical detail behind it:

```swift
if let error = paypercut.lastError {
    // error.code       — same code as the .error event, or nil for a network failure
    // error.message    — what the buyer saw
    // error.detail     — the technical reason (never card data)
    // error.requestId  — the failed API request's id, when there is one
    // error.stage      — where it failed; rawValue: session_load, confirmation_session, tokenization, wallet, three_ds, payment_method_create
    logger.error("Paypercut \(error.stage.rawValue) \(error.code ?? "-"): \(error.detail ?? "-") [\(error.requestId ?? "-")]")
}
```

Read it from your `onEvent` handler when you receive `.error`. With `enableLogging`, the SDK also prints it. Quote the `code`, `requestId` and approximate time when you contact Paypercut support. Card and wallet tokenization failures are also recorded on our side.

---

## Re-running 3-D Secure

Confirmation is **server-to-server**: your backend confirms the payment against the Paypercut API with your secret key. Sometimes that confirm needs a fresh 3-D Secure authentication for the card — the API responds with `status: requires_action` and a **`use_sdk`** next action (`use_sdk.sdk == "three_d_secure"`). Because the challenge runs on-device, your backend relays that action's `metadata` down to the app, the app runs the challenge, and the resulting proof goes back up for your backend to re-confirm with.

Plan for this from your first confirm call — any card confirm can come back `requires_action`.

> **This step is a direct call, not an SDK event.** The `onEvent` stream and the `paymentSheet` result belong to the *sheet* — they end once you have the `pm_…` (`.paymentMethodCreated` / `onResult`). The retrigger is separate: you call `handleNextAction(...)`, an `async` function that **returns** a `ThreeDSProof` (or throws). Nothing new arrives on `onEvent`. So the whole arc is: sheet returns the `pm_…` → your backend confirms → on `requires_action`, call `handleNextAction`, which returns the proof → your backend re-confirms with it.

**1. Your backend confirms and inspects the response.** On `requires_action`, read the `use_sdk` next action and forward its `metadata` to the app:

```jsonc
// Paypercut confirm response (server-to-server)
{
  "status": "requires_action",
  "next_action": {
    "type": "use_sdk",
    "use_sdk": {
      "sdk": "three_d_secure",
      "metadata": {
        "vault_token_ref": "tok_…",        // or "vault_token_intent_ref"
        "payment_intent": "pi_…",
        "attempt": "att_…",
        "vault": "bt",
        "action_phase": "provider_recovery"
      }
    }
  }
}
```

Trigger the app step only when `next_action.type == "use_sdk"` **and** `use_sdk.sdk == "three_d_secure"`. (A top-level `three_d_secure` next action is the *web* browser flow — it does not apply to the native SDK.)

**2. The app runs the challenge and returns a proof.** Build the action straight from the forwarded
`use_sdk.metadata` — the SDK resolves everything else (the tokenization key and the card brand) itself:

```swift
// Your backend forwarded use_sdk.metadata (contains vault_token_ref / vault_token_intent_ref).
let action = PaypercutThreeDSAction(metadata: serverResponse.useSdkMetadata)
do {
    let proof = try await paypercut.handleNextAction(action)
    // Send the proof to your backend; it re-confirms (step 3).
    try await reConfirmThreeDSOnYourBackend(proof)
} catch {
    showError((error as? PaypercutError)?.displayMessage ?? "Authentication failed.")
}
```

**3. Your backend re-confirms, server-to-server**, passing the proof as `payment_method_options.card.three_d_secure`. That call returns the terminal outcome (succeeded / failed).

`handleNextAction` presents the issuer's challenge if required and returns a `ThreeDSProof` (`cryptogram`, `electronicCommerceIndicator`, `transactionId`, `version`). It uses the amount, currency, and account the `Paypercut` instance was created with, and throws if authentication fails, is cancelled, or yields no proof. The SDK only produces the proof — the confirm and the re-confirm are both server-to-server calls your backend owns.

---

## Handling the confirm result

The confirm (and re-confirm) is **your backend's** call, so its result is handled on your side — **not** by the SDK. The SDK is checkout-less: it returns the `pm_…` and, when asked, runs the 3-D Secure retrigger; it never sees the confirm's outcome. Your backend inspects the Payment Intent's **`status`** and shows the buyer the right screen:

| `status` | What it means | What to show the buyer |
|---|---|---|
| `succeeded` | Authorized (and captured) | Success |
| `requires_capture` | Authorized, awaiting your capture | Success (authorized) |
| `processing` | Still confirming asynchronously | "Payment is still processing — don't retry"; poll the Payment Intent or wait for a webhook |
| `requires_action` | A client step is required | If `use_sdk` / `three_d_secure`, run the [retrigger](#re-running-3-d-secure); otherwise you can't complete it |
| `requires_payment_method` | The attempt was **declined** | A decline — show the reason, let the buyer try another card |
| `canceled` | The intent was canceled | Failure |

**Show the reason from the response.** On a decline (`requires_payment_method` / `canceled`) the confirm response carries **`last_payment_error`** — use its shopper-safe **`message`** (and the stable `message_code` for your own localization) as the buyer-facing reason, falling back to a generic "please use another payment method" when it's absent. Never surface raw processor diagnostics.

For the full contract and the outcome fields, see:

- [Payment Intents](https://docs.paypercut.io/docs/start-with-the-api/payment-intents) — lifecycle statuses, create + confirm, and `last_payment_error`
- [Understand payment outcomes](https://docs.paypercut.io/docs/accept-payments/understand-payment-outcomes) — `status`, outcome, `failure_code` / `failure_message`, customer vs. merchant messaging
- [Declines](https://docs.paypercut.io/docs/accept-payments/declines) — decline reasons and how to respond
- [Confirm a Payment Intent](https://docs.paypercut.io/api-reference/tag/payment-intent/post/v1/payment_intents/id/confirm) — the endpoint reference

---

## Payment methods

You control which methods appear through the config you pass:

- **Card** — an inline card form (captured into Paypercut's PCI-compliant vault; PAN never touches your app). Shown when `"card"` is in `paymentMethodTypes` (the default). When `allowSaveCard` is on, a "save card" checkbox lets the buyer opt in to reuse the card later.
- **Apple Pay** — the native Apple Pay button appears when the device supports it, you pass `applePayMerchantIdentifier`, and a payment processing certificate for that Merchant ID is active in your Merchant Dashboard for the current mode (see *Apple Pay setup*). Apple Pay also returns the buyer's billing address.
- **Saved cards** — pass one or more `savedPaymentMethods` (fetched server-to-server for your customer) and they're offered for one-tap selection; selecting one returns its `pm_…` as-is.
- **BLIK** (Poland / PLN) — add `"blik"` to `paymentMethodTypes`. Returns the entered **code** (`.blik`), not a payment method — your backend confirms the payment with the code and polls the result.

### Billing address & customer email

- `billingAddressCollection` controls the billing-address section. `.required` always shows it; `.auto` (default) shows it only when you supply a `billingAddress` prefill (rendered collapsed to a summary the buyer can expand and edit). Country, address line 1, city, and postal code are required: if the prefill is missing any of them, the section starts expanded with those fields marked **Required** so the buyer can complete it. Apple Pay requests the buyer's billing address under the same rule. The collected address comes back on `pm.billingDetails.address`.
- `customerEmail` hides the sheet's email field and uses the value for `billing_details` and the 3-D Secure cardholder — pass it when you already know who the buyer is.

## Save a card for future payments

The SDK does not save cards itself. It tells you whether the card should be kept, and **your backend saves it** when it confirms the payment.

Read `saveForFutureUse` on the returned payment method (`PaymentMethodCreated`):

| Mode | `saveForFutureUse` |
|---|---|
| `.payment` | `true` when the customer ticked **Save card for future use**, otherwise `false` |
| `.setup` (Add card) and `.subscription` | always `true` |

When it is `true`, create the Payment Intent on your backend with the customer and `setup_future_usage`:

```bash
curl https://api.paypercut.io/v1/payment_intents \
  -H "Authorization: Bearer sk_test_…" \
  -H "Content-Type: application/json" \
  -d '{
    "amount": 2500,
    "currency": "EUR",
    "payment_method": "pm_…",
    "customer": "01HD7M6DRKZ4Q4QEVWJB0RC1S6",
    "setup_future_usage": "on_session",
    "confirm": true
  }'
```

- Use `on_session` when future payments happen while the customer is present in your checkout.
- Use `off_session` when you charge the card later without the customer present, such as subscriptions or a card you save now to charge later.
- Pass the same customer to the SDK (`customer:`) and to the Payment Intent. When you pass `customer:`, the SDK sends it with the payment method it creates.
- When `saveForFutureUse` is `false`, omit `setup_future_usage`. The card is used for this payment only.

Paypercut attaches the card to the customer after the Payment Intent is confirmed and the customer completes any required authentication.

## Saving a card for later (setup mode)

Set `mode: .setup` to collect and save a card **without charging** — the "Add a card" flow. In setup mode the sheet:

- shows a **"Save card"** button (no amount) — the CTA always reads "Save card" regardless of `submitType`;
- always saves the card, so it shows no save-card checkbox and reports `saveForFutureUse = true`;
- **does not** offer existing saved cards — it captures a *new* card.

Pass the `customer` id so the saved card is attributed to that customer, and use `amount: 0`:

```swift
let paypercut = Paypercut(
    publishableKey: "pk_test_…",
    amount: 0,                 // no charge in setup mode
    currency: "EUR",
    mode: .setup,
    customer: "01ABCDEF…"      // attribute the saved card to this customer
)
```

The result is the same as payment mode — you get a `pm_…` in `onResult` — except that `pm.saveForFutureUse` is always `true`. **The SDK does not attach the card to the customer or create a setup intent** — that is a server-to-server step your backend performs with your secret key after we return the `pm_…`. See [Saving for future use](https://docs.paypercut.io/docs/start-with-the-api/payment-intents#saving-for-future-use) for how to prepare the payment method for future off-session use.

**Adding a card without a payment.** Setup mode (Add card) collects and secures the card, but it is not saved to the customer on its own. The recommended way to save a card to a customer today is to complete a payment with it through the normal flow: present the sheet in `.payment` mode with the customer, and when `saveForFutureUse` is `true`, confirm the Payment Intent with the same customer and `setup_future_usage`. The card is saved to the customer once that payment succeeds.

### Apple Pay setup

Apple Pay needs a one-time merchant setup. **Nothing certificate-related lives in your app** — your app carries only your Apple Pay **merchant identifier** in its entitlement (that entitlement is how Apple knows the app is yours — there is no `.well-known` file or domain step for apps). The certificate exchange happens between **Apple** and **Paypercut**, with you as the go-between in your Apple Developer account.

#### Before you start — checklist

Make sure all of these are true, or Apple Pay won't appear / won't complete:

- [ ] A **paid Apple Developer Program** membership.
- [ ] Your Merchant ID uses the `merchant.` prefix — e.g. `merchant.com.yourcompany.yourapp` (**not** your app's bundle id).
- [ ] You use a **separate Merchant ID for sandbox and for live** — e.g. `merchant.com.yourcompany.yourapp.sandbox` and `merchant.com.yourcompany.yourapp`. A Merchant ID has one active payment processing certificate, so one Merchant ID cannot serve both modes.
- [ ] The **Apple Pay capability** is enabled on your app target and lists both Merchant IDs (this writes them into your app's entitlement).
- [ ] You pass the Merchant ID for the current mode to the SDK as `applePayMerchantIdentifier` at `Paypercut(…)` init (omit to hide Apple Pay).
- [ ] You've **uploaded a payment processing certificate** in the Merchant Dashboard (below) for each Merchant ID: the sandbox one in **sandbox** mode, the live one in **live** mode — and **activated** each in Apple Developer.
- [ ] You test on a **real device** — Apple Pay does not run in the iOS Simulator. In sandbox, sign in with an [Apple sandbox tester account](https://developer.apple.com/apple-pay/sandbox-testing/) and add Apple's test cards to Wallet.

Then complete the setup:

**1. Create your Apple Pay Merchant ID** — *you*

[Apple Developer portal](https://developer.apple.com/account) → **Certificates, Identifiers & Profiles** → **Identifiers** → **Merchant IDs** → create `merchant.com.yourcompany.yourapp`. Must start with `merchant.`.

**2. Enable Apple Pay in your app** — *you*

In Xcode: app target → **Signing & Capabilities** → **+ Capability** → **Apple Pay**, tick the Merchant ID. Then pass that same string to the SDK **at init**:

```swift
Paypercut(
    publishableKey: "pk_test_…",
    amount: 2500,
    currency: "EUR",
    applePayMerchantIdentifier: "merchant.com.yourcompany.yourapp"
)
```

**3. Register the Merchant ID with Paypercut** — *you, in the Merchant Dashboard and Apple Developer*

Certificates are registered per mode: switch the Merchant Dashboard to **sandbox** and complete these steps for your sandbox Merchant ID, then switch to **live** and repeat them, with a new CSR, for your live Merchant ID. Use the same Merchant Dashboard account and mode for every step — the CSR only matches a certificate uploaded to the account and mode that created it.

1. In the [Merchant Dashboard](https://dashboard.paypercut.io), open **Settings → Payments → Apple Pay** and click **Add**. **Download the certificate signing request** (`apple_pay.certSigningRequest`). Paypercut generates its key; upload the certificate within 7 days, after which the CSR expires.
2. In [Apple Developer](https://developer.apple.com/account/resources/identifiers/list/merchant) → **Merchant IDs**, select your Merchant ID and click **Create Certificate** under **Apple Pay Payment Processing Certificate**. Upload the CSR, then download the `.cer` file Apple issues.
3. Back in the dashboard, upload the `.cer` and click **Submit**. Paypercut checks that Apple issued it for your Merchant ID and from this CSR.
4. Return to Apple Developer, select the Merchant ID, and **activate** the certificate you just created. Until it is active, Apple encrypts tokens for the previous certificate and Paypercut cannot decrypt them (tokenization fails).

> **Activating revokes the Merchant ID's other certificates.** Apple revokes every previous payment processing certificate for that Merchant ID, and revocation cannot be undone. If the Merchant ID already processes Apple Pay through another provider, that integration stops working — use a new Merchant ID for Paypercut instead.

**None of these files go into your app** — only the merchant identifier (already in your entitlement) does. (Native Apple Pay has **no** domain-verification / `.well-known` step — that applies only to web Apple Pay.)

#### What registration does (and doesn't) affect

Registration is a **one-time setup per mode** that lets Paypercut **decrypt** your Apple Pay tokens — it's what makes the SDK offer Apple Pay **at all**:

- **Without registration** in the current mode: the sheet doesn't show the Apple Pay button.
- **With registration**: the tap produces a `pm_…` → you **confirm it on your backend exactly like any card or saved-card payment method.**

It does **not** change how you charge. Confirming the `pm_…` server-to-server is the same standard call for Apple Pay, card, and saved cards — there's no Apple-Pay-specific step on your backend.

> **Note.** Apple Pay is pre-authenticated (like a 3DS cryptogram) → frictionless, no 3D Secure challenge.
>
> In **sandbox / test mode**, test with Apple's sandbox test cards. A working sandbox flow confirms your sandbox certificate, not your live one.

---

## Localization

The sheet is localized into 18 languages and follows the `locale` you pass (or the device locale). Customer-facing strings, currency formatting, and the amount are localized automatically; a string with no translation for a locale falls back to English.

---

## Changelog

Release history is in [CHANGELOG.md](./CHANGELOG.md).

---

## Support

- Developer docs: <https://docs.paypercut.io>
- Publishable keys are covered in the API reference.
- Bugs: open an issue (see [CONTRIBUTING.md](CONTRIBUTING.md)). Security vulnerabilities: follow [SECURITY.md](SECURITY.md).

---

## License

The SDK is released under the [MIT License](LICENSE). The Visa, Mastercard and BLIK names and marks bundled in the SDK belong to their owners and are not covered by this license.
