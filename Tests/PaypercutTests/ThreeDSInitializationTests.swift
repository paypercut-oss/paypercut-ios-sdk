import XCTest
@testable import Paypercut

final class ThreeDSInitializationTests: XCTestCase {

    private struct StartFailed: Error, Equatable {}

    /// Records the order of events across the initializer and the code waiting on it.
    private final class Timeline: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [String] = []
        func record(_ event: String) { lock.lock(); events.append(event); lock.unlock() }
        var recorded: [String] { lock.lock(); defer { lock.unlock() }; return events }
    }

    func testWaitsForTheCompletionNotJustTheReturn() async throws {
        let timeline = Timeline()

        try await awaitThreeDSInitialization { (completion: @escaping @Sendable ([String]?) -> Void) in
            // Like the native SDK: return first, report readiness later.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                timeline.record("completed")
                completion([])
            }
            timeline.record("returned")
        }
        timeline.record("resumed")

        XCTAssertEqual(timeline.recorded, ["returned", "completed", "resumed"])
    }

    func testWarningsStillCountAsInitialized() async throws {
        try await awaitThreeDSInitialization { (completion: @escaping @Sendable ([String]?) -> Void) in
            completion(["Device is rooted"])
        }
    }

    func testNilCompletionFailsInitialization() async {
        do {
            try await awaitThreeDSInitialization { (completion: @escaping @Sendable ([String]?) -> Void) in
                completion(nil)
            }
            XCTFail("expected ThreeDSInitializationFailed")
        } catch {
            XCTAssertEqual(error as? ThreeDSInitializationFailed, ThreeDSInitializationFailed())
        }
    }

    func testThrowingBeforeCompletionFailsWithThatError() async {
        do {
            try await awaitThreeDSInitialization { (_: @escaping @Sendable ([String]?) -> Void) in
                throw StartFailed()
            }
            XCTFail("expected StartFailed")
        } catch {
            XCTAssertEqual(error as? StartFailed, StartFailed())
        }
    }

    func testACompletionAfterAThrowIsIgnored() async {
        do {
            try await awaitThreeDSInitialization { (completion: @escaping @Sendable ([String]?) -> Void) in
                completion(nil)
                throw StartFailed()
            }
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? ThreeDSInitializationFailed, ThreeDSInitializationFailed())
        }
    }

    func testRepeatedCompletionsResumeOnce() async throws {
        try await awaitThreeDSInitialization { (completion: @escaping @Sendable ([String]?) -> Void) in
            completion([])
            completion(nil)
            completion([])
        }
    }

    func testResumeGuardClaimsOnce() {
        let guardOnce = ResumeGuard()
        XCTAssertTrue(guardOnce.claim())
        XCTAssertFalse(guardOnce.claim())
    }
}
