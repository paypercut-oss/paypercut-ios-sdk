import Foundation

/// A 3-D Secure action your server asks the app to complete. When your server-to-server confirm
/// returns a `use_sdk` next action (`use_sdk.sdk == "three_d_secure"`), forward its `metadata` to the
/// app and build this from it (or construct it directly). Exactly one of `vaultTokenId` /
/// `vaultTokenIntentId` identifies the card to re-authenticate.
public struct PaypercutThreeDSAction: Sendable {
    public let vaultTokenId: String?
    public let vaultTokenIntentId: String?
    /// The payment intent whose current attempt needs 3DS, from `metadata.payment_intent`.
    public let paymentIntent: String?

    public init(vaultTokenId: String? = nil, vaultTokenIntentId: String? = nil, paymentIntent: String? = nil) {
        self.vaultTokenId = vaultTokenId
        self.vaultTokenIntentId = vaultTokenIntentId
        self.paymentIntent = paymentIntent
    }

    /// Builds the action from the `use_sdk` next action's `metadata` (the `vault_token_ref` /
    /// `vault_token_intent_ref` and `payment_intent` your server received on the confirm response).
    public init(metadata: [String: String]) {
        self.vaultTokenId = metadata["vault_token_ref"]
        self.vaultTokenIntentId = metadata["vault_token_intent_ref"]
        self.paymentIntent = metadata["payment_intent"]
    }
}

public extension Paypercut {
    /// Re-runs 3-D Secure for a card when your server's confirm returns a `use_sdk` next action
    /// (`use_sdk.sdk == "three_d_secure"`), and returns the authentication proof.
    ///
    /// The flow is server-driven: your server confirms the payment (server-to-server, with your secret
    /// key), receives the `use_sdk` next action, and forwards its `metadata` to the app. The app calls
    /// this, which runs the 3DS challenge on device and returns a `ThreeDSProof`. Send that proof back
    /// to your server, which re-confirms with it (`payment_method_options.card.three_d_secure`). The
    /// amount, currency, and account context come from the values this instance was created with.
    ///
    /// Throws if authentication fails, is cancelled, or yields no proof.
    @MainActor
    func handleNextAction(
        _ action: PaypercutThreeDSAction,
        cardholderName: String? = nil,
        cardholderEmail: String? = nil
    ) async throws -> ThreeDSProof {
        guard action.vaultTokenId != nil || action.vaultTokenIntentId != nil else {
            throw PaypercutError.api(
                code: "invalid_next_action",
                serverMessage: "The 3-D Secure action is missing a card reference.",
                httpStatus: 0
            )
        }

        // Create the 3DS session for the re-confirm. Prefer the payment_intent variant; fall back to the
        // confirmation session. Best-effort.
        if let paymentIntentId = action.paymentIntent, !paymentIntentId.isEmpty {
            do {
                let sessionId = try await confirmationSessionAPI().createThreeDSSession(paymentIntentId: paymentIntentId)
                lastThreeDSSessionId = sessionId
            } catch {
            }
        } else if let confirmationSessionId = lastConfirmationSessionId {
            do {
                let sessionId = try await confirmationSessionAPI().createThreeDSSession(confirmationSessionId: confirmationSessionId)
                lastThreeDSSessionId = sessionId
            } catch {
            }
        }
        #if canImport(ThreeDS)
        let elements = try await threeDSElementsSession()
        guard let btKey = elements.btPublicKey else {
            throw PaypercutError.api(
                code: "three_ds_unavailable",
                serverMessage: "3-D Secure is not available for this account.",
                httpStatus: 0
            )
        }
        let provider = BasisTheoryThreeDSProvider(
            authenticationEndpoint: config.environment.threeDSAuthenticationURL,
            challengeResultEndpoint: config.environment.threeDSChallengeResultURL,
            merchantKey: config.publishableKey,
            account: config.account,
            amount: config.amount,
            currency: config.currency,
            currencyScale: config.currencyScale,
            proceedOnUnavailable: config.proceedOnThreeDSUnavailable
        )
        let auth: ThreeDSAuthentication
        do {
            auth = try await provider.authenticate(
                tokenId: action.vaultTokenId,
                tokenIntentId: action.vaultTokenIntentId,
                cardBrand: nil,
                btPublicKey: btKey,
                livemode: config.publishableKey.hasPrefix("pk_live"),
                cardholderName: cardholderName,
                cardholderEmail: cardholderEmail ?? config.customerEmail,
                threeDSSessionId: lastThreeDSSessionId,
                // A server-driven step-up forces a challenge preference on the re-confirm.
                requestChallenge: true
            )
        } catch let failure as ThreeDSSessionStartFailure {
            throw await reportThreeDSSessionStartFailure(failure)
        }
        switch auth.outcome {
        case let .authenticated(proof?):
            // Poll until the 3DS session settles so the re-confirm sees the server-verified outcome.
            await pollThreeDSSessionUntilTerminal()
            return proof
        case .authenticated(nil):
            throw PaypercutError.api(
                code: "three_ds_no_proof",
                serverMessage: "Authentication completed but returned no proof.",
                httpStatus: 0
            )
        case let .failed(reason):
            throw PaypercutError.api(code: "three_ds_failed", serverMessage: reason, httpStatus: 0)
        }
        #else
        throw PaypercutError.api(
            code: "three_ds_unavailable",
            serverMessage: "3-D Secure is not available in this build.",
            httpStatus: 0
        )
        #endif
    }

    /// Polls the current 3DS session's `refresh` until it settles. Best-effort.
    @MainActor
    private func pollThreeDSSessionUntilTerminal() async {
        guard let sessionId = lastThreeDSSessionId else {
            return
        }
        await confirmationSessionAPI().pollThreeDSSessionUntilTerminal(threeDSSessionId: sessionId)
    }

    /// Loads the elements session for a 3-D Secure retrigger and checks it belongs to the configured
    /// account. `referrerHost` is required to receive the 3-D Secure configuration.
    internal func threeDSElementsSession() async throws -> ElementsSession {
        let elements = try await elementsSessionAPI().fetch(
            currency: config.currency,
            amount: config.amount,
            mode: config.mode.rawValue,
            referrerHost: config.environment.bffBaseURL.host
        )
        try elements.verifyAccount(config.account)
        return elements
    }
}

extension Paypercut {
    /// Reports a 3-D Secure session that could not be started on the current 3DS session
    /// (best-effort) and returns the buyer-safe error to surface: code `threeds_unavailable`. A card
    /// whose 3-D Secure version the app can't run gets its own message, since retrying won't help.
    func reportThreeDSSessionStartFailure(_ failure: ThreeDSSessionStartFailure) async -> PaypercutError {
        await recordThreeDSSessionStartFailure(failure)
        let key = failure.unsupportedMessageVersion == nil ? "ppc.error.threeds" : "ppc.error.threedsVersionUnsupported"
        return .api(
            code: "threeds_unavailable",
            serverMessage: Localization.string(key, locale: config.locale),
            httpStatus: 0
        )
    }

    /// Records the start failure on the current 3DS session. Best-effort.
    func recordThreeDSSessionStartFailure(_ failure: ThreeDSSessionStartFailure) async {
        guard let threeDSSessionId = lastThreeDSSessionId else { return }
        try? await confirmationSessionAPI().sendThreeDSSessionStartFailed(threeDSSessionId: threeDSSessionId, failure: failure)
    }
}
