#if canImport(BasisTheoryElements)
import SwiftUI
import UIKit

extension Color {
    /// Builds a colour from a packed ARGB value (e.g. `0xFF33E39A`).
    init(argb: UInt32) {
        self.init(
            .sRGB,
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255,
            opacity: Double((argb >> 24) & 0xFF) / 255
        )
    }
}

extension UIColor {
    /// Builds a colour from a packed ARGB value (e.g. `0xFF33E39A`).
    convenience init(argb: UInt32) {
        self.init(
            red: CGFloat((argb >> 16) & 0xFF) / 255,
            green: CGFloat((argb >> 8) & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255,
            alpha: CGFloat((argb >> 24) & 0xFF) / 255
        )
    }
}

/// Resolves an `Appearance` into SwiftUI values used across the sheet.
struct PaypercutTheme {
    let appearance: Appearance

    var brand: Color { Color(argb: appearance.brandColor) }
    /// Content colour on top of the brand colour (e.g. the Pay button label).
    var brandContrast: Color { Color(argb: appearance.brandColorContrast) }
    /// Accent colour for interactive elements (selected radio, Privacy link, field cursor).
    var accent: Color { Color(argb: appearance.accentColor) }
    /// Content colour on top of the accent colour.
    var accentContrast: Color { Color(argb: appearance.accentColorContrast) }
    var cornerRadius: CGFloat { appearance.borderRadius }

    /// The sheet's background fill. `.clear` (transparent) when unset, so the sheet keeps sitting on
    /// the host app's background.
    var surface: Color {
        appearance.surfaceColor.map { Color(argb: $0) } ?? .clear
    }
    /// Primary text colour in the sheet. Falls back to the system's primary colour when unset.
    var onSurface: Color {
        appearance.onSurfaceColor.map { Color(argb: $0) } ?? .primary
    }
    /// Typed text in input fields: `onSurfaceColor`, else the system label colour.
    var textUIColor: UIColor {
        appearance.onSurfaceColor.map { UIColor(argb: $0) } ?? .label
    }

    /// Opacity applied to the text colour for placeholder text.
    static let placeholderOpacity: CGFloat = 0.45

    /// Placeholder text in empty input fields: the text colour dimmed to `placeholderOpacity`,
    /// resolved per light / dark appearance.
    var placeholderUIColor: UIColor {
        let text = textUIColor
        return UIColor { traits in
            let resolved = text.resolvedColor(with: traits)
            return resolved.withAlphaComponent(resolved.cgColor.alpha * Self.placeholderOpacity)
        }
    }

    var placeholder: Color { Color(uiColor: placeholderUIColor) }

    /// Colour of card-field borders and dividers. Falls back to the default hairline when unset.
    var outline: Color {
        appearance.outlineColor.map { Color(argb: $0) } ?? Color.secondary.opacity(0.3)
    }

    /// `nil` means "follow the system" (no forced scheme).
    var preferredColorScheme: ColorScheme? {
        switch appearance.theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// A `Font` in the configured `fontFamily` (scaled relative to `style`), or the system font for
    /// that style when no family is set. iOS resolves fonts installed in the host app — unlike
    /// Android's downloadable Google Fonts — and falls back silently if the family isn't present.
    func font(_ style: Font.TextStyle) -> Font {
        guard let family = appearance.fontFamily, !family.isEmpty else { return .system(style) }
        return .custom(family, size: Self.pointSize(for: style), relativeTo: style)
    }

    private static func pointSize(for style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        @unknown default: return 17
        }
    }
}
#endif
