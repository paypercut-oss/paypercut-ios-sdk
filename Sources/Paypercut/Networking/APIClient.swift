import Foundation

/// Thin async `URLSession` wrapper. JSON in / JSON out, snake_case conversion both ways, and API
/// error decoding. No PCI-sensitive data ever passes through here — card data is tokenized on-device
/// before any request is built.
struct APIClient {
    let baseURL: URL
    let account: String?
    let enableLogging: Bool
    private let session: URLSession
    private let requestIds: RequestIdTracker?

    init(baseURL: URL, account: String? = nil, enableLogging: Bool = false, session: URLSession = .shared, requestIds: RequestIdTracker? = nil) {
        self.baseURL = baseURL
        self.account = account
        self.enableLogging = enableLogging
        self.session = session
        self.requestIds = requestIds
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    func get<Response: Decodable>(
        _ path: String,
        query: [URLQueryItem] = []
    ) async throws -> Response {
        try await send(method: "GET", path: path, query: query, body: Optional<Data>.none)
    }

    func post<Body: Encodable, Response: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        body: Body
    ) async throws -> Response {
        let encoded: Data
        do {
            encoded = try Self.encoder.encode(body)
        } catch {
            throw PaypercutError.decoding(underlying: String(describing: error))
        }
        return try await send(method: "POST", path: path, query: query, body: encoded)
    }

    private func send<Response: Decodable>(
        method: String,
        path: String,
        query: [URLQueryItem],
        body: Data?
    ) async throws -> Response {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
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
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        log("→ \(method) \(url.absoluteString)")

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
        log("← \(http.statusCode) \(url.lastPathComponent)")

        guard (200..<300).contains(http.statusCode) else {
            requestIds?.recordFailure(http)
            throw Self.apiError(from: data, status: http.statusCode)
        }

        do {
            return try Self.decoder.decode(Response.self, from: data)
        } catch {
            throw PaypercutError.decoding(underlying: String(describing: error))
        }
    }

    private static func apiError(from data: Data, status: Int) -> PaypercutError {
        struct ServerError: Decodable { let code: String?; let message: String? }
        if let parsed = try? JSONDecoder().decode(ServerError.self, from: data),
           let message = parsed.message {
            return .api(code: parsed.code, serverMessage: message, httpStatus: status)
        }
        return .api(code: nil, serverMessage: "Request failed (\(status)).", httpStatus: status)
    }

    private func log(_ message: @autoclosure () -> String) {
        guard enableLogging else { return }
        print("[Paypercut] \(message())")
    }
}

