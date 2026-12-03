import Foundation

/// Fetches the elements session (tokenization public key + wallet config) from the Paypercut API
/// using the publishable key.
struct ElementsSessionAPI {
    let client: APIClient
    let publishableKey: String

    /// `GET {api}/v1/elements/sessions?key=pk&type=deferred_intent&currency=…&deferred_intent[…]`.
    func fetch(currency: String, amount: Int?, mode: String = "payment", paymentMethodTypes: [String] = [], referrerHost: String? = nil) async throws -> ElementsSession {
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
        // Only `card` / `apple_pay` / `google_pay` are accepted as requested types here; drop anything
        // outside the allowed set. Other methods (e.g. BLIK) come back based on availability.
        let allowedRequestTypes: Set<String> = ["card", "apple_pay", "google_pay"]
        for type in paymentMethodTypes where allowedRequestTypes.contains(type) {
            query.append(URLQueryItem(name: "deferred_intent[payment_method_types]", value: type))
        }
        if let referrerHost {
            query.append(URLQueryItem(name: "referrer_host", value: referrerHost))
        }
        query.append(URLQueryItem(name: "_sdk_version", value: PaypercutSDK.clientVersion))
        return try await client.get("/v1/elements/sessions", query: query)
    }
}
