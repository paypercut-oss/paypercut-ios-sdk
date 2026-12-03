import Foundation

/// Errors surfaced by the SDK's networking layer. The API's own `code`/`message` pass through when
/// present; transport/decoding failures map to `.transport` / `.decoding` with a generic message.
public enum PaypercutError: Error, Sendable {
    /// A structured error returned by the API (`{ "code": …, "message": … }`) with the HTTP status.
    case api(code: String?, serverMessage: String, httpStatus: Int)
    /// A transport failure (no response, timeout, connectivity).
    case transport(underlying: String)
    /// The response could not be decoded.
    case decoding(underlying: String)

    /// A buyer-safe message. The API's message passes through; everything else is generic.
    public var displayMessage: String {
        switch self {
        case let .api(_, serverMessage, _):
            return serverMessage
        case .transport, .decoding:
            return "Something went wrong. Please try again."
        }
    }
}
