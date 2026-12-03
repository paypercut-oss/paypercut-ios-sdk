import Foundation

/// Every HTTP header name the SDK sets.
enum PaypercutHeaders {
    static let account = "Paypercut-Account"
    static let publishableKey = "x-paypercut-key"
    static let threeDSContext = "x-paypercut-3ds-context"
    static let sdkVersion = "X-Paypercut-SDK-Version"
    static let sdkPlatform = "X-Paypercut-SDK-Platform"

    /// The connected-account header — empty when no account is set.
    static func account(_ account: String?) -> [String: String] {
        guard let account else { return [:] }
        return [Self.account: account]
    }

    /// Headers sent on every Paypercut API request: SDK identification plus the connected account.
    static func api(account: String?) -> [String: String] {
        [sdkVersion: PaypercutSDK.version, sdkPlatform: PaypercutSDK.platform]
            .merging(Self.account(account)) { _, new in new }
    }
}

extension URLRequest {
    mutating func setHeaders(_ headers: [String: String]) {
        headers.forEach { setValue($0.value, forHTTPHeaderField: $0.key) }
    }
}
