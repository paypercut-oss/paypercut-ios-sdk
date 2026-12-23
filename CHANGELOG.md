# Changelog

All notable changes to the Paypercut Checkout iOS SDK are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html). A release is cut by pushing a
`vMAJOR.MINOR.PATCH` git tag — with Swift Package Manager the tag **is** the version, so consumers
resolve it directly from the repository (`.package(url: …, from: "MAJOR.MINOR.PATCH")`).

> 2.0.3 is the first public release. Earlier versions were internal releases, published before this
> repository was public; they are not available from it and are not supported.

## [Unreleased]

### Added
- `Paypercut.lastError`: the most recent error the sheet showed, with its code, technical detail,
  API request id and stage (`stage.rawValue` is snake_case, e.g. `session_load`), for your logs.

### Changed
- When an error has no translated message, the buyer sees the generic message with a reference line
  (`Ref: <code> · <request id>`) instead of the API's own text. Codes with a translated message
  (for example `card_declined`) always show it.
- 3-D Secure failures show the translated message only.
- `PaymentMethodResult.failed` is now returned when the sheet cannot load, after the `.error` event,
  and the sheet finishes like `.created` and `.cancelled`. Handle `.failed` by dismissing the sheet
  and showing its message.

### Removed
- **Breaking:** `PaypercutEvent.expired`. It was never emitted; delete any `.expired` case from your
  `onEvent` handler. An expired session arrives as `.error` with code `session_expired`.
- **Breaking:** `PaymentSheetState.failed`. A load failure now ends the sheet with
  `PaymentSheetState.result(.failed(message:))`.

### Fixed
- Apple Pay tokenization failures are now recorded, like card failures.
- A card whose 3-D Secure version can't run in the app (below 2.2.0) now shows "This card can't be
  verified in the app. Please use another card." instead of a temporary-unavailability message.
  With `proceedOnThreeDSUnavailable`, the sheet continues without 3-D Secure, as it does for an
  `unavailable` result.

## [2.0.4] - 2026-12-21

### Fixed
- Apple Pay appears in the payment sheet once a payment processing certificate for your
  `applePayMerchantIdentifier` is added in the Merchant Dashboard for the current mode.
- Apple Pay payments in sandbox and live are processed with the certificate you added.

### Changed
- `WalletTokenizer.tokenizeApplePay` takes a `merchantRegistrationId`.

### Deprecated
- `ElementsSession.applePayActive` and `ElementsSession.applePayMerchantRef`; the sheet no longer
  uses them.

## [2.0.3] - 2026-12-02

First public release of the Paypercut Checkout iOS SDK.

### Added
- Native SwiftUI payment sheet — card, Apple Pay, and saved cards — presented with a single
  call. Card data is tokenized on-device into Paypercut's PCI-compliant vault; the SDK returns a
  payment method (`pm_…`) for your backend to charge and never moves money itself.
- Initialize with your publishable key, amount, and currency.
- `PaymentMethodResult` (`created` / `blik` / `cancelled` / `failed`) and observational `PaypercutEvent`s.
- BLIK — returns the entered code for your backend to confirm and poll.
- 3-D Secure — automatic in-sheet authentication, plus `handleNextAction(_:)` for a server-driven
  step-up after confirm.
- `submitType`-driven Pay-button labels, and a setup-mode ("Save card") flow with an opt-in to save
  the card for future payments.
- Connected account support for platforms.
- Optional billing-address collection (`billingAddressCollection`).
- `Appearance` branding overrides (colours, corner radius, font, and surface / text / outline) and a
  localized UI.
- An agent skill for integrating the SDK with AI coding assistants.

### Fixed
- Apple Pay tokens created at the vault now expire after 48 hours instead of being kept until the
  device card expires. Nothing reads them after the payment is authorized.

### Requirements
- iOS 15+, SwiftUI.

[Unreleased]: https://github.com/paypercut-oss/paypercut-ios-sdk/compare/v2.0.4...HEAD
[2.0.4]: https://github.com/paypercut-oss/paypercut-ios-sdk/compare/v2.0.3...v2.0.4
[2.0.3]: https://github.com/paypercut-oss/paypercut-ios-sdk/releases/tag/v2.0.3
