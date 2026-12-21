/// Development logging, printed only when the integrator sets `enableLogging`.
enum PaypercutLog {
    static func debug(_ enabled: Bool, _ message: @autoclosure () -> String) {
        guard enabled else { return }
        print("[Paypercut] \(message())")
    }
}
