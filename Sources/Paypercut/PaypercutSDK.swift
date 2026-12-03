/// SDK identification sent with API requests. Update `version` when cutting a release.
enum PaypercutSDK {
    static let version = "2.0.3"
    static let platform = "ios"

    /// `paypercut-ios/<version>`, sent as the elements session's `_sdk_version`.
    static var clientVersion: String { "paypercut-\(platform)/\(version)" }

    /// Attached as `metadata` to the requests that accept it.
    static var metadata: [String: String] { ["sdk_platform": platform, "sdk_version": version] }
}
