# Changelog

All notable changes to the Paypercut Checkout iOS SDK are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html). A release is cut by pushing a
`vMAJOR.MINOR.PATCH` git tag — with Swift Package Manager the tag **is** the version, so consumers
resolve it directly from the repository (`.package(url: …, from: "MAJOR.MINOR.PATCH")`).

> 2.0.3 is the first public release. Earlier versions were internal releases, published before this
> repository was public; they are not available from it and are not supported.

## [Unreleased]

### Fixed
- Apple Pay now appears in the sheet. Availability comes from a native-app session for your
  `applePayMerchantIdentifier` (`mobile_app_id`), backed by the payment processing certificate you
  upload in the Merchant Dashboard. Previously the SDK read the payment-domain wallet, which is never
  active for an app, so the button never showed.
- Apple Pay tokens are tokenized with the merchant registration for your Merchant ID in live and
  sandbox, so the vault decrypts them with your certificate. Sandbox no longer substitutes mock
  payment data, which the vault rejected (`422 Test payment data not allowed`).
- Test-mode Apple Pay is tokenized against `api.test.basistheory.com`, the endpoint test tenants
  must use.

### Changed
- With `enableLogging`, each Apple Pay step is logged (sheet presentation, authorization and the
  certificate hash Apple encrypted with, tokenization result, payment method creation).
- `WalletTokenizer.tokenizeApplePay` takes a `merchantRegistrationId`.

### Deprecated
- `ElementsSession.applePayActive` and `ElementsSession.applePayMerchantRef`. They describe the
  web payment-domain wallet; the sheet no longer uses them.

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

[Unreleased]: https://github.com/paypercut-oss/paypercut-ios-sdk/compare/v2.0.3...HEAD
[2.0.3]: https://github.com/paypercut-oss/paypercut-ios-sdk/releases/tag/v2.0.3
