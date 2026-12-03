# Contributing

Thanks for your interest in the Paypercut iOS SDK.

## Reporting bugs

Bug reports are welcome. Open an issue with the SDK version, the iOS version and device, the steps to reproduce, and what you expected to happen.

Never post API keys, card numbers, customer data or full payment payloads in an issue. Redact identifiers you are unsure about.

For questions about your Paypercut account or a specific payment, contact Paypercut support rather than opening an issue. To report a security vulnerability, follow [SECURITY.md](SECURITY.md).

## Pull requests

External pull requests are reviewed at our discretion and may not be merged. For anything larger than a small fix, open an issue first so we can agree on the approach.

Pull requests must:

- target `main` and pass CI (`swift test` and the iOS build);
- use [Conventional Commits](https://www.conventionalcommits.org) for the title;
- keep card tokenization on-device and 3-D Secure intact.
