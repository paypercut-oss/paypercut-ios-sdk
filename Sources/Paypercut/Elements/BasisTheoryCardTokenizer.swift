#if canImport(BasisTheoryElements)
import Foundation
import BasisTheoryElements

/// Tokenizes the manual card fields on-device. Payment mode mints a **token intent** (rich card
/// metadata, `token_intent_id`); setup/subscription mints a **token** (`token_id`). The PAN is
/// captured only inside the card input elements and is replaced with element references during
/// tokenization.
@MainActor
final class BasisTheoryCardTokenizer: CardTokenizer {
    private let elements: BasisTheoryCardElements

    init(elements: BasisTheoryCardElements) {
        self.elements = elements
    }

    func tokenizeCard(btPublicKey: String, mode: TokenizationMode) async throws -> TokenizedCard {
        let data = elements.tokenizationData()
        switch mode {
        case .payment:
            let intent = try await TokenIntentClient(apiKey: btPublicKey)
                .createTokenIntent(request: CreateTokenIntentRequest(type: "card", data: data))
            return Self.map(intent)
        case .setup:
            let response = try await Self.createToken(data: data, apiKey: btPublicKey)
            return TokenizedCard.fromToken(
                id: response.id,
                fingerprint: response.fingerprint,
                responseData: response.data?.value as? [String: Any],
                element: elements.cardDetails()
            )
        }
    }

    private static func map(_ intent: TokenIntent) -> TokenizedCard {
        let card = intent.card
        return TokenizedCard(
            brand: card?.brand,
            last4: card?.last4,
            bin: card?.bin,
            fingerprint: intent.fingerprint,
            funding: card?.funding,
            country: card?.issuerCountry?.alpha2,
            expMonth: card?.expirationMonth,
            expYear: card?.expirationYear,
            wallet: nil,
            scaRequired: card?.authentication == "sca_required",
            tokenIntentId: intent.id
        )
    }

    private static func createToken(data: [String: Any], apiKey: String) async throws -> CreateTokenResponse {
        try await withCheckedThrowingContinuation { continuation in
            BasisTheoryElements.createToken(
                body: CreateToken(type: "card", data: data),
                apiKey: apiKey
            ) { response, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let response {
                    continuation.resume(returning: response)
                } else {
                    continuation.resume(throwing: PaypercutError.transport(underlying: "empty token response"))
                }
            }
        }
    }
}
#endif
