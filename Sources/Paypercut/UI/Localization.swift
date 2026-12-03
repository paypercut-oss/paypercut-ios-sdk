import Foundation

/// Resolves the payment sheet's UI + error strings from the SDK's bundled `.strings`.
///
/// Honors an explicit `PaypercutConfig.locale` (BCP-47) when given, falling back to the device
/// locale and then English. Keys missing from a locale fall back to `en.lproj`, so buyers see
/// English, not a raw key.
enum Localization {
    /// Looks up `key`, preferring the bundle for `locale` (full tag then language subtag) and
    /// falling back to the module's default resolution.
    static func string(_ key: String, locale: String?) -> String {
        if let bundle = overrideBundle(for: locale) {
            let value = bundle.localizedString(forKey: key, value: missing, table: nil)
            if value != missing { return value }
        }
        return Bundle.module.localizedString(forKey: key, value: key, table: nil)
    }

    /// Same as `string(_:locale:)` but substitutes positional arguments via `String(format:)`.
    static func string(_ key: String, locale: String?, _ arguments: CVarArg...) -> String {
        String(format: string(key, locale: locale), arguments: arguments)
    }

    private static let missing = "\u{0}__ppc_missing__"

    /// The `.lproj` bundle for `locale`, trying the full tag ("pt-BR") then its language ("pt").
    private static func overrideBundle(for locale: String?) -> Bundle? {
        guard let locale, !locale.isEmpty else { return nil }
        let language = String(locale.prefix { $0 != "-" && $0 != "_" })
        for code in [locale, language] where !code.isEmpty {
            if let path = Bundle.module.path(forResource: code, ofType: "lproj"),
               let bundle = Bundle(path: path) {
                return bundle
            }
        }
        return nil
    }
}
