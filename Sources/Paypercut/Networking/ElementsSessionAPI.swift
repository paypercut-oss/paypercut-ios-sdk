import Foundation

/// Fetches the elements session (tokenization public key + wallet config) from the Paypercut API
/// using the publishable key.
struct ElementsSessionAPI {
    let client: APIClient
    let publishableKey: String

    /// `GET {api}/v1/elements/sessions?key=pk&type=deferred_intent&currency=…&deferred_intent[…]`.
    func fetch(currency: String, amount: Int?, mode: String = "payment", paymentMethodTypes: [String] = [], referrerHost: String? = nil) async throws -> ElementsSession {
        var query = deferredIntentQuery(currency: currency, amount: amount, mode: mode)
        // Only `card` / `apple_pay` / `google_pay` are accepted as requested types here; drop anything
        // outside the allowed set. Other methods (e.g. BLIK) come back based on availability.
        let allowedRequestTypes: Set<String> = ["card", "apple_pay", "google_pay"]
        for type in paymentMethodTypes where allowedRequestTypes.contains(type) {
            query.append(URLQueryItem(name: "deferred_intent[payment_method_types]", value: type))
        }
        if let referrerHost {
            query.append(URLQueryItem(name: "referrer_host", value: referrerHost))
        }
        return try await get(query)
    }

    /// The native-app session for an Apple Pay merchant identifier: `mobile_app_id=<identifier>`. The
    /// API resolves the Apple Pay wallet from the certificate registered for that identifier and
    /// returns it under top-level `wallets.apple_pay`. It rejects `referrer_host` (and the other
    /// browser parameters) alongside `mobile_app_id`, so this is a separate call from `fetch`.
    func fetchNativeApplePay(mobileAppId: String, currency: String, amount: Int?, mode: String = "payment") async throws -> ElementsSession {
        var query = deferredIntentQuery(currency: currency, amount: amount, mode: mode)
        query.append(URLQueryItem(name: "mobile_app_id", value: mobileAppId))
        return try await get(query)
    }

    private func deferredIntentQuery(currency: String, amount: Int?, mode: String) -> [URLQueryItem] {
        var query = [
            URLQueryItem(name: "type", value: "deferred_intent"),
            URLQueryItem(name: "key", value: publishableKey),
            URLQueryItem(name: "currency", value: currency),
            URLQueryItem(name: "deferred_intent[mode]", value: mode),
            URLQueryItem(name: "deferred_intent[currency]", value: currency),
        ]
        if let amount {
            query.append(URLQueryItem(name: "deferred_intent[amount]", value: String(amount)))
        }
        return query
    }

    private func get(_ query: [URLQueryItem]) async throws -> ElementsSession {
        var query = query
        query.append(URLQueryItem(name: "_sdk_version", value: PaypercutSDK.clientVersion))
        return try await client.get("/v1/elements/sessions", query: query)
    }
}
