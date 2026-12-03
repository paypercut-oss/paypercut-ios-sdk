#if canImport(ThreeDS) && canImport(UIKit)
import Foundation
import ThreeDS
import UIKit

/// 3-D Secure provider backed by the native `ThreeDS` module. Runs `createSession` →
/// `startChallenge`; a mandated ACS challenge is presented natively over the top view controller.
/// Authentication is performed against `authenticationEndpoint`. Guarded by `#if canImport(ThreeDS)`
/// so the SDK builds without the dependency.
public struct BasisTheoryThreeDSProvider: ThreeDSProvider {
    /// The 3DS authentication endpoint the challenge session is posted to. Supplied per environment
    /// by the SDK config.
    private let authenticationEndpoint: URL
    /// The merchant publishable key and purchase context, sent as headers to the authentication
    /// endpoint.
    private let merchantKey: String
    /// Connected account the authentication acts on; `nil` uses the publishable key's own account.
    private let account: String?
    private let amount: Int
    private let currency: String
    private let currencyScale: Int
    /// The challenge-result endpoint: after the native challenge, the authentication proof (CAVV/ECI)
    /// is fetched here.
    private let challengeResultEndpoint: URL
    /// When 3DS comes back `unavailable`, proceed (authenticated-without-proof) instead of failing.
    private let proceedOnUnavailable: Bool

    public init(authenticationEndpoint: URL, challengeResultEndpoint: URL, merchantKey: String, account: String? = nil, amount: Int, currency: String, currencyScale: Int, proceedOnUnavailable: Bool = false) {
        self.authenticationEndpoint = authenticationEndpoint
        self.challengeResultEndpoint = challengeResultEndpoint
        self.merchantKey = merchantKey
        self.account = account
        self.amount = amount
        self.currency = currency
        self.currencyScale = currencyScale
        self.proceedOnUnavailable = proceedOnUnavailable
    }

    public func authenticate(tokenId: String?, tokenIntentId: String?, cardBrand: String?, btPublicKey: String, livemode: Bool, cardholderName: String?, cardholderEmail: String?, threeDSSessionId: String?, requestChallenge: Bool) async throws -> ThreeDSAuthentication {
        let first = try await attempt(forceChallenge: requestChallenge, tokenId: tokenId, tokenIntentId: tokenIntentId, cardBrand: cardBrand, btPublicKey: btPublicKey, livemode: livemode, cardholderName: cardholderName, cardholderEmail: cardholderEmail, threeDSSessionId: threeDSSessionId)
        // Frictionless rejection: retry once with a mandated challenge so the buyer can authenticate
        // interactively. Skipped when the first attempt already forced a challenge.
        if first.status == "rejected" && !requestChallenge {
            return try await attempt(forceChallenge: true, tokenId: tokenId, tokenIntentId: tokenIntentId, cardBrand: cardBrand, btPublicKey: btPublicKey, livemode: livemode, cardholderName: cardholderName, cardholderEmail: cardholderEmail, threeDSSessionId: threeDSSessionId).authentication
        }
        return first.authentication
    }

    /// Runs one authentication attempt (createSession → challenge → proof). `forceChallenge` sends the
    /// `challenge-requested` preference so the ACS mandates a step-up. Returns the outcome plus the raw
    /// provider status (so the caller can decide whether to retry a frictionless rejection).
    private func attempt(forceChallenge: Bool, tokenId: String?, tokenIntentId: String?, cardBrand: String?, btPublicKey: String, livemode: Bool, cardholderName: String?, cardholderEmail: String?, threeDSSessionId: String?) async throws -> (authentication: ThreeDSAuthentication, status: String?) {
        let headers = try threeDSAuthenticationHeaders(
            merchantKey: merchantKey,
            account: account,
            context: ThreeDSContext(
                cardBrand: cardBrand,
                amount: amount,
                currency: currency,
                currencyScale: currencyScale,
                cardholderName: cardholderName,
                cardholderEmail: cardholderEmail,
                threeDSSessionId: threeDSSessionId,
                forceChallenge: forceChallenge
            )
        )
        let service = try Self.makeService(btPublicKey: btPublicKey, livemode: livemode, endpoint: authenticationEndpoint, headers: headers)
        try await awaitThreeDSInitialization { completion in
            try await service.initialize(completion: completion)
        }

        // Payment mode → token intent → `token_intent_id`; setup → token → `token_id`. A token-intent id
        // cannot be passed as `token_id`.
        let session: CreateThreeDsSessionResponse
        do {
            if let tokenIntentId {
                session = try await service.createSession(tokenIntentId: tokenIntentId)
            } else if let tokenId {
                session = try await service.createSession(tokenId: tokenId)
            } else {
                return (ThreeDSAuthentication(outcome: .failed(reason: "no token or token intent for 3DS")), nil)
            }
        } catch {
            throw ThreeDSSessionStartFailure(underlying: error)
        }

        guard let viewController = await Self.topViewController() else {
            return (ThreeDSAuthentication(outcome: .failed(reason: "no view controller available to present the 3DS challenge"), providerSessionId: session.id, cardBrand: session.cardBrand), nil)
        }

        let status = try await Self.runChallenge(service: service, sessionId: session.id, viewController: viewController)
        let outcome = mapStatus(status)
        guard case .authenticated = outcome else {
            return (ThreeDSAuthentication(outcome: outcome, providerSessionId: session.id, cardBrand: session.cardBrand), status)
        }
        // Fetch the auth proof (CAVV/ECI/…) to attach to the payment. A failure here doesn't fail the
        // payment — proceed authenticated-without-proof.
        let proof = try? await Self.fetchProof(
            endpoint: challengeResultEndpoint,
            sessionId: session.id,
            headers: threeDSChallengeResultHeaders(merchantKey: merchantKey, account: account)
        )
        return (ThreeDSAuthentication(outcome: .authenticated(proof), providerSessionId: session.id, cardBrand: session.cardBrand), status)
    }

    private static func makeService(btPublicKey: String, livemode: Bool, endpoint: URL, headers: [String: String]) throws -> ThreeDSService {
        var builder = ThreeDSService.builder()
            .withApiKey(btPublicKey)
            .withAuthenticationEndpoint(endpoint.absoluteString, headers)
        if !livemode {
            builder = builder.withSandbox()
        }
        return try builder.build()
    }

    /// Runs the native challenge and returns the raw provider status (`successful` / `attempted` /
    /// `failed` / `unavailable` / `rejected`) from whichever callback fires.
    @MainActor
    private static func runChallenge(
        service: ThreeDSService,
        sessionId: String,
        viewController: UIViewController
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let resumed = ResumeGuard()
            Task { @MainActor in
                do {
                    try await service.startChallenge(
                        sessionId: sessionId,
                        viewController: viewController,
                        onCompleted: { result in
                            guard resumed.claim() else { return }
                            continuation.resume(returning: result.status)
                        },
                        onFailure: { result in
                            guard resumed.claim() else { return }
                            continuation.resume(returning: result.status)
                        }
                    )
                } catch {
                    guard resumed.claim() else { return }
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// `successful` / `attempted` → authenticated; `unavailable` → authenticated only when
    /// `proceedOnUnavailable` is set; everything else (`failed`, `rejected`, …) → failed.
    private func mapStatus(_ status: String) -> ThreeDSOutcome {
        switch status {
        case "successful", "attempted":
            return .authenticated(nil)
        case "unavailable" where proceedOnUnavailable:
            return .authenticated(nil)
        default:
            return .failed(reason: "3DS \(status)")
        }
    }

    /// GETs the challenge-result and maps it to `ThreeDSProof`. Returns `nil` if the proof is
    /// incomplete so the caller can proceed authenticated-without-inline-proof.
    private static func fetchProof(endpoint: URL, sessionId: String, headers: [String: String]) async throws -> ThreeDSProof? {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "sessionId", value: sessionId)]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setHeaders(headers)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        let body = try JSONDecoder().decode(ChallengeResultBody.self, from: data)
        guard !body.cryptogram.isEmpty else { return nil }
        return ThreeDSProof(
            cryptogram: body.cryptogram,
            electronicCommerceIndicator: body.eci,
            transactionId: body.transactionId,
            version: body.version
        )
    }

    private struct ChallengeResultBody: Decodable {
        let cryptogram: String
        let eci: String
        let transactionId: String
        let version: String
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.first?.windows.first
        var top = keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

#endif
