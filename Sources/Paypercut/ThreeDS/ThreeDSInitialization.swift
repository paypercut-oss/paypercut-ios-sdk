import Foundation

/// The native 3-D Secure SDK reported that it could not initialize.
struct ThreeDSInitializationFailed: Error, Equatable {}

/// Starts the native 3-D Secure SDK's initialization and waits until it has actually finished.
///
/// The SDK's `initialize(completion:)` returns as soon as initialization has been *requested*;
/// readiness is reported only through `completion` (warnings on success, `nil` on failure). Creating
/// a session before that fails with "SDKNotInitialized: initialization in progress".
func awaitThreeDSInitialization<Warnings>(
    _ start: @escaping @Sendable (_ completion: @escaping @Sendable (Warnings?) -> Void) async throws -> Void
) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        let resumed = ResumeGuard()
        Task {
            do {
                try await start { warnings in
                    guard resumed.claim() else { return }
                    if warnings == nil {
                        continuation.resume(throwing: ThreeDSInitializationFailed())
                    } else {
                        continuation.resume()
                    }
                }
            } catch {
                guard resumed.claim() else { return }
                continuation.resume(throwing: error)
            }
        }
    }
}

/// Lets a continuation be resumed once when more than one callback may fire.
final class ResumeGuard: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
