import XCTest
@testable import Paypercut

final class ThreeDSActionTests: XCTestCase {

    func testMetadataInitReadsVaultTokenRef() {
        let action = PaypercutThreeDSAction(metadata: [
            "vault_token_ref": "tok_123",
            "payment_intent": "pi_1",
            "attempt": "att_1",
            "vault": "bt",
            "action_phase": "provider_recovery",
        ])
        XCTAssertEqual(action.vaultTokenId, "tok_123")
        XCTAssertNil(action.vaultTokenIntentId)
    }

    func testMetadataInitReadsVaultTokenIntentRef() {
        let action = PaypercutThreeDSAction(metadata: ["vault_token_intent_ref": "toi_456"])
        XCTAssertEqual(action.vaultTokenIntentId, "toi_456")
        XCTAssertNil(action.vaultTokenId)
    }
}
