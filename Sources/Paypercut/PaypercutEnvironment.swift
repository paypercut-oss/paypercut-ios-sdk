import Foundation

/// Selects which Paypercut hosts the SDK talks to. Integrations use `.prod`, the default.
///
/// The SDK only ever targets Paypercut hosts: `custom(bffBaseURL:apiBaseURL:)` rejects any base URL
/// outside `paypercut.io` and `paypercut.net`, so an app cannot point the SDK at another host.
public struct PaypercutEnvironment: Sendable, Equatable {
    /// The Paypercut API base URL, authenticated with the publishable key.
    let apiBaseURL: URL

    /// Base URL for the 3-D Secure endpoints and the referrer host.
    let bffBaseURL: URL

    private init(bffBaseURL: URL, apiBaseURL: URL) {
        self.bffBaseURL = bffBaseURL
        self.apiBaseURL = apiBaseURL
    }

    /// Paypercut production.
    public static let prod = PaypercutEnvironment(
        bffBaseURL: URL(string: "https://buy.paypercut.io")!,
        apiBaseURL: URL(string: "https://api.paypercut.io")!
    )

    /// Targets non-production Paypercut hosts, for Paypercut's own development builds. Unsupported
    /// for integrations; it may change or be removed in any release.
    ///
    /// Each URL must be an `https` origin (no path, query, fragment, port or credentials) whose host
    /// is `paypercut.io`, `paypercut.net` or one of their subdomains.
    @_spi(PaypercutInternal)
    public static func custom(bffBaseURL: String, apiBaseURL: String) throws -> PaypercutEnvironment {
        PaypercutEnvironment(
            bffBaseURL: try requirePaypercutOrigin(name: "bffBaseURL", bffBaseURL),
            apiBaseURL: try requirePaypercutOrigin(name: "apiBaseURL", apiBaseURL)
        )
    }

    /// The 3-D Secure authentication endpoint.
    var threeDSAuthenticationURL: URL {
        bffBaseURL.appendingPathComponent("api/3ds/authenticate/mobile")
    }

    /// The 3-D Secure challenge-result endpoint. After a challenge completes, the SDK fetches the
    /// authentication proof (CAVV/ECI) here to attach to the payment method.
    var threeDSChallengeResultURL: URL {
        bffBaseURL.appendingPathComponent("api/3ds/challenge-result/mobile")
    }

    private static let allowedDomains = ["paypercut.io", "paypercut.net"]

    private static func requirePaypercutOrigin(name: String, _ value: String) throws -> URL {
        func invalid(_ reason: String) -> PaypercutEnvironmentError {
            .invalidBaseURL(name: name, reason: reason)
        }
        guard let components = URLComponents(string: value) else { throw invalid("is not a valid URL") }
        guard components.scheme?.lowercased() == "https" else { throw invalid("must use https") }
        guard components.user == nil, components.password == nil else { throw invalid("must not contain credentials") }
        guard components.port == nil else { throw invalid("must not set a port") }
        guard components.path.isEmpty || components.path == "/" else { throw invalid("must not have a path") }
        guard components.query == nil, components.fragment == nil else {
            throw invalid("must not have a query or fragment")
        }
        guard let host = components.host?.lowercased(),
              allowedDomains.contains(where: { host == $0 || host.hasSuffix(".\($0)") }),
              let url = URL(string: "https://\(host)") else {
            throw invalid("must be a paypercut.io or paypercut.net host")
        }
        return url
    }
}

/// Why `PaypercutEnvironment.custom(bffBaseURL:apiBaseURL:)` rejected a base URL.
@_spi(PaypercutInternal)
public enum PaypercutEnvironmentError: Error, Equatable, CustomStringConvertible {
    case invalidBaseURL(name: String, reason: String)

    public var description: String {
        switch self {
        case let .invalidBaseURL(name, reason): return "\(name) \(reason)"
        }
    }
}
