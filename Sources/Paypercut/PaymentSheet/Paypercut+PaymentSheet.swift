#if canImport(BasisTheoryElements)
import SwiftUI

public extension Paypercut {
    /// The SwiftUI payment sheet. Present it (e.g. in a `.sheet` or pushed view); it loads the
    /// session, renders the enabled methods, produces a payment method (or a BLIK code), and calls
    /// back exactly once through `onResult`.
    ///
    /// - Parameters:
    ///   - applePayMerchantIdentifier: optional per-presentation override for the Apple Pay merchant
    ///     id. Prefer setting it once on `Paypercut(applePayMerchantIdentifier:)`; this
    ///     parameter falls back to that config value when `nil`. Omit both to hide Apple Pay.
    ///   - onEvent: observational lifecycle events (analytics / logging).
    ///   - onResult: the single terminal outcome.
    @MainActor
    func paymentSheet(
        applePayMerchantIdentifier: String? = nil,
        onEvent: @escaping (PaypercutEvent) -> Void = { _ in },
        onResult: @escaping (PaymentMethodResult) -> Void
    ) -> some View {
        PaymentSheetView(
            checkout: self,
            applePayMerchantIdentifier: applePayMerchantIdentifier ?? config.applePayMerchantIdentifier,
            theme: PaypercutTheme(appearance: config.appearance),
            onEvent: onEvent,
            onResult: onResult
        )
    }
}
#endif
