import Foundation

/// Creates a confirmation session and records tokenization + 3-D Secure events on it.
///
/// Uses a plain encoder with explicit `CodingKeys` (not `APIClient`) because the event payloads mix
/// snake_case and camelCase keys that must match the wire contract verbatim.
struct ConfirmationSessionAPI {
    let baseURL: URL
    let publishableKey: String
    var account: String? = nil
    /// Sent on 3-D Secure session creates when set.
    var customer: String? = nil
    var session: URLSession = .shared
    var enableLogging: Bool = false
    var requestIds: RequestIdTracker? = nil

    /// `POST /v1/confirmation_sessions` → the confirmation session id. `customer` (`01…`) and `wallet`
    /// (`apple_pay` / `google_pay`) are sent when present; nil values are omitted from the body. The SDK
    /// platform and version are always sent as `metadata`.
    func create(amount: Int, currency: String, customer: String?, wallet: String?) async throws -> String {
        struct Body: Encodable {
            let key: String
            let amount: Int
            let currency: String
            let customer: String?
            let wallet: String?
            let metadata: [String: String]
        }
        struct Response: Decodable { let id: String }
        let response: Response = try await post(
            path: "/v1/confirmation_sessions",
            body: Body(key: publishableKey, amount: amount, currency: currency, customer: customer, wallet: wallet, metadata: PaypercutSDK.metadata)
        )
        return response.id
    }

    /// `POST /v1/confirmation_sessions/{id}/events` → records `confirmation_session.tokenization_failed`.
    func sendTokenizationFailed(confirmationSessionId: String, wallet: String?, errorMessage: String) async throws {
        let encodedId = confirmationSessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? confirmationSessionId
        let body = TokenizationFailedEvent(publishableKey: publishableKey, provider: wallet ?? "bt", errorMessage: errorMessage)
        struct Empty: Decodable {}
        let _: Empty = try await post(path: "/v1/confirmation_sessions/\(encodedId)/events", body: body)
    }

    /// `POST /v1/three_d_secure_sessions/{id}/events` → records `three_d_secure_session.failed` when the
    /// native 3-D Secure session could not be started.
    func sendThreeDSSessionStartFailed(threeDSSessionId: String, failure: ThreeDSSessionStartFailure) async throws {
        let encodedId = threeDSSessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threeDSSessionId
        let body = ThreeDSSessionFailedEvent(publishableKey: publishableKey, failure: failure)
        struct Empty: Decodable {}
        let _: Empty = try await post(path: "/v1/three_d_secure_sessions/\(encodedId)/events", body: body)
    }

    /// `POST /v1/three_d_secure_sessions/{id}/refresh` → returns the settled status projection.
    func refreshThreeDSSession(threeDSSessionId: String, idempotencyKey: String) async throws -> ThreeDSSessionStatus {
        let encodedId = threeDSSessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threeDSSessionId
        let dto: ThreeDSSessionStatusDTO = try await postNoBody(
            path: "/v1/three_d_secure_sessions/\(encodedId)/refresh",
            query: [URLQueryItem(name: "key", value: publishableKey)],
            idempotencyKey: idempotencyKey
        )
        return dto.toStatus()
    }

    /// `GET /v1/three_d_secure_sessions/{id}/status` → read-only status projection (fallback for refresh).
    func getThreeDSSessionStatus(threeDSSessionId: String) async throws -> ThreeDSSessionStatus {
        let encodedId = threeDSSessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? threeDSSessionId
        let dto: ThreeDSSessionStatusDTO = try await get(
            path: "/v1/three_d_secure_sessions/\(encodedId)/status",
            query: [URLQueryItem(name: "key", value: publishableKey)]
        )
        return dto.toStatus()
    }

    /// Polls `refresh` (with `status` as a fallback) until the 3DS session is terminal, bounded by a 60s
    /// deadline. Best-effort; returns the last observed status, or nil if none.
    @discardableResult
    func pollThreeDSSessionUntilTerminal(threeDSSessionId: String) async -> ThreeDSSessionStatus? {
        let deadline = Date().addingTimeInterval(60)
        var attempt = 0
        var last: ThreeDSSessionStatus?
        while Date() < deadline {
            attempt += 1
            let status: ThreeDSSessionStatus?
            do {
                status = try await refreshThreeDSSession(threeDSSessionId: threeDSSessionId, idempotencyKey: "\(threeDSSessionId):refresh:\(attempt)")
            } catch {
                status = try? await getThreeDSSessionStatus(threeDSSessionId: threeDSSessionId)
            }
            guard let status else {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                continue
            }
            last = status
            if status.terminal { return status }
            guard status.retryable && status.pollingRecommended else {
                return status
            }
            let delayMs = min(30_000, max(250, status.recommendedAfterMs))
            try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
        }
        return last
    }

    /// `POST /v1/three_d_secure_sessions` (confirmation_session variant) → the 3DS session id.
    func createThreeDSSession(confirmationSessionId: String) async throws -> String {
        struct Body: Encodable {
            let key: String
            let confirmationSession: String
            let customer: String?
            enum CodingKeys: String, CodingKey {
                case key
                case confirmationSession = "confirmation_session"
                case customer
            }
        }
        struct Response: Decodable { let id: String }
        let response: Response = try await post(
            path: "/v1/three_d_secure_sessions",
            body: Body(key: publishableKey, confirmationSession: confirmationSessionId, customer: customer)
        )
        return response.id
    }

    /// `POST /v1/three_d_secure_sessions` (payment_intent variant) → the 3DS session id for the
    /// re-confirm retrigger.
    func createThreeDSSession(paymentIntentId: String) async throws -> String {
        struct Body: Encodable {
            let key: String
            let paymentIntent: String
            let customer: String?
            enum CodingKeys: String, CodingKey {
                case key
                case paymentIntent = "payment_intent"
                case customer
            }
        }
        struct Response: Decodable { let id: String }
        let response: Response = try await post(
            path: "/v1/three_d_secure_sessions",
            body: Body(key: publishableKey, paymentIntent: paymentIntentId, customer: customer)
        )
        return response.id
    }

    /// `POST /v1/confirmation_sessions/{id}/events` → records `confirmation_session.tokenization_succeeded`.
    func sendTokenizationSucceeded(confirmationSessionId: String, tokenized: TokenizedCard) async throws {
        let encodedId = confirmationSessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? confirmationSessionId
        let body = TokenizationSucceededEvent(publishableKey: publishableKey, tokenized: tokenized)
        struct Empty: Decodable {}
        let _: Empty = try await post(path: "/v1/confirmation_sessions/\(encodedId)/events", body: body)
    }

    // MARK: - Transport (plain encoder — no snake_case key conversion)

    private func post<Body: Encodable, Response: Decodable>(path: String, body: Body) async throws -> Response {
        try await send(method: "POST", path: path, query: [], body: try JSONEncoder().encode(body), idempotencyKey: nil)
    }

    private func postNoBody<Response: Decodable>(path: String, query: [URLQueryItem], idempotencyKey: String? = nil) async throws -> Response {
        try await send(method: "POST", path: path, query: query, body: nil, idempotencyKey: idempotencyKey)
    }

    private func get<Response: Decodable>(path: String, query: [URLQueryItem]) async throws -> Response {
        try await send(method: "GET", path: path, query: query, body: nil, idempotencyKey: nil)
    }

    private func send<Response: Decodable>(method: String, path: String, query: [URLQueryItem], body: Data?, idempotencyKey: String?) async throws -> Response {
        let trimmedBase = baseURL.absoluteString.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard var components = URLComponents(string: trimmedBase + path) else {
            throw PaypercutError.transport(underlying: "invalid URL for path \(path)")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else {
            throw PaypercutError.transport(underlying: "invalid URL components for path \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setHeaders(PaypercutHeaders.api(account: account))
        if let idempotencyKey { request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        if enableLogging { print("[Paypercut] → \(method) \(url.absoluteString)") }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw PaypercutError.transport(underlying: String(describing: error))
        }
        guard let http = response as? HTTPURLResponse else {
            throw PaypercutError.transport(underlying: "non-HTTP response")
        }
        if enableLogging { print("[Paypercut] ← \(http.statusCode) \(url.lastPathComponent)") }
        guard (200..<300).contains(http.statusCode) else {
            requestIds?.recordFailure(http)
            if let parsed = try? JSONDecoder().decode(ConfirmationSessionServerError.self, from: data), let message = parsed.message {
                throw PaypercutError.api(code: parsed.code, serverMessage: message, httpStatus: http.statusCode)
            }
            throw PaypercutError.api(code: nil, serverMessage: "Request failed (\(http.statusCode)).", httpStatus: http.statusCode)
        }
        // Tolerate an empty body (the events endpoint returns no content we need).
        let payload = data.isEmpty ? Data("{}".utf8) : data
        do {
            return try JSONDecoder().decode(Response.self, from: payload)
        } catch {
            throw PaypercutError.decoding(underlying: String(describing: error))
        }
    }
}

private struct ConfirmationSessionServerError: Decodable {
    let code: String?
    let message: String?
}

// MARK: - 3DS session status projection (refresh / status)

/// A provider-neutral 3DS session status projection returned by refresh/status.
struct ThreeDSSessionStatus: Sendable {
    let status: String
    let terminal: Bool
    let retryable: Bool
    let pollingRecommended: Bool
    let recommendedAfterMs: Int
}

private struct ThreeDSSessionStatusDTO: Decodable {
    let status: String?
    let terminal: Bool?
    let retryable: Bool?
    let polling: Polling?

    struct Polling: Decodable {
        let recommended: Bool?
        let recommendedAfterMs: Int?
        enum CodingKeys: String, CodingKey {
            case recommended
            case recommendedAfterMs = "recommended_after_ms"
        }
    }

    func toStatus() -> ThreeDSSessionStatus {
        ThreeDSSessionStatus(
            status: status ?? "unknown",
            terminal: terminal ?? false,
            retryable: retryable ?? false,
            pollingRecommended: polling?.recommended ?? false,
            recommendedAfterMs: polling?.recommendedAfterMs ?? 2000
        )
    }
}

// MARK: - tokenization_failed event body

private struct ThreeDSSessionFailedEvent: Encodable {
    let key: String
    let type = "three_d_secure_session.failed"
    let idempotencyKey: String
    let occurredAt: String
    let data: FailureData

    enum CodingKeys: String, CodingKey {
        case key, type, data
        case idempotencyKey = "idempotency_key"
        case occurredAt = "occurred_at"
    }

    init(publishableKey: String, failure: ThreeDSSessionStartFailure) {
        self.key = publishableKey
        self.idempotencyKey = UUID().uuidString
        self.occurredAt = ISO8601DateFormatter().string(from: Date())
        self.data = FailureData(message: "3-D Secure could not be started", reason: ThreeDSSessionStartFailure.reason, providerErrorCode: failure.detail)
    }

    struct FailureData: Encodable {
        let message: String
        let reason: String
        let providerErrorCode: String

        enum CodingKeys: String, CodingKey {
            case message, reason
            case providerErrorCode = "provider_error_code"
        }
    }
}

private struct TokenizationFailedEvent: Encodable {
    let key: String
    let type = "confirmation_session.tokenization_failed"
    let idempotencyKey: String
    let occurredAt: String
    let provider: String
    let data: FailureData

    enum CodingKeys: String, CodingKey {
        case key, type, provider, data
        case idempotencyKey = "idempotency_key"
        case occurredAt = "occurred_at"
    }

    init(publishableKey: String, provider: String, errorMessage: String) {
        self.key = publishableKey
        self.idempotencyKey = UUID().uuidString
        self.occurredAt = ISO8601DateFormatter().string(from: Date())
        self.provider = provider
        self.data = FailureData(error: errorMessage)
    }

    struct FailureData: Encodable { let error: String }
}

// MARK: - tokenization_succeeded event body (explicit keys match the wire contract)

private struct TokenizationSucceededEvent: Encodable {
    let key: String
    let type = "confirmation_session.tokenization_succeeded"
    let idempotencyKey: String
    let occurredAt: String
    let provider: String
    let providerRequestId: String?
    let data: EventData

    enum CodingKeys: String, CodingKey {
        case key, type, data, provider
        case idempotencyKey = "idempotency_key"
        case occurredAt = "occurred_at"
        case providerRequestId = "provider_request_id"
    }

    init(publishableKey: String, tokenized: TokenizedCard) {
        self.key = publishableKey
        self.idempotencyKey = UUID().uuidString
        self.occurredAt = ISO8601DateFormatter().string(from: Date())
        self.provider = tokenized.wallet ?? "bt"
        self.providerRequestId = tokenized.tokenIntentId ?? tokenized.tokenId
        self.data = EventData(tokenized: tokenized)
    }

    struct EventData: Encodable {
        let vault = "bt"
        let vaultTokenRef: String
        let vaultTokenIntentRef: String
        let authentication = ""
        let paymentMethod: PaymentMethodBlock

        enum CodingKeys: String, CodingKey {
            case vault, authentication
            case vaultTokenRef = "vault_token_ref"
            case vaultTokenIntentRef = "vault_token_intent_ref"
            case paymentMethod = "payment_method"
        }

        init(tokenized: TokenizedCard) {
            // Single-use cards ride on a token intent; saved cards on a token ref.
            self.vaultTokenIntentRef = tokenized.tokenIntentId ?? ""
            self.vaultTokenRef = tokenized.tokenIntentId == nil ? (tokenized.tokenId ?? "") : ""
            self.paymentMethod = PaymentMethodBlock(tokenized: tokenized)
        }

        struct PaymentMethodBlock: Encodable {
            let kind = "card"
            let card: CardBlock
            init(tokenized: TokenizedCard) { self.card = CardBlock(tokenized: tokenized) }

            struct CardBlock: Encodable {
                // camelCase on the wire — do not convert.
                let networkToken: String? = nil
                let details: Details
                init(tokenized: TokenizedCard) { self.details = Details(tokenized: tokenized) }

                struct Details: Encodable {
                    let brand: String?
                    let funding: String?
                    let country: String?
                    let last4: String?
                    let bin: String?
                    let expMonth: Int?
                    let expYear: Int?
                    let issuer: String?
                    let segment: String?
                    let fingerprint: String?

                    enum CodingKeys: String, CodingKey {
                        case brand, funding, country, last4, bin, issuer, segment, fingerprint
                        case expMonth, expYear // camelCase on the wire
                    }

                    /// Unknown details are omitted rather than sent as placeholders.
                    init(tokenized: TokenizedCard) {
                        self.brand = tokenized.brand
                        self.funding = tokenized.funding
                        self.country = tokenized.country
                        self.last4 = tokenized.last4
                        self.bin = tokenized.bin
                        self.expMonth = tokenized.expMonth
                        self.expYear = tokenized.expYear
                        self.issuer = tokenized.issuer
                        self.segment = tokenized.segment
                        self.fingerprint = tokenized.fingerprint
                    }
                }
            }
        }
    }
}
