import CoreGraphics

/// Which colour scheme the sheet renders in.
public enum AppearanceTheme: Sendable {
    case system
    case light
    case dark
}

/// Branding overrides for the payment sheet. All optional — defaults render Paypercut's own theme.
public struct Appearance: Sendable {
    public var theme: AppearanceTheme
    /// CTA / brand colour as ARGB (e.g. `0xFF33E39A`).
    public var brandColor: UInt32
    /// Content colour shown on top of the brand colour (e.g. the Pay button label), as ARGB.
    public var brandColorContrast: UInt32
    /// Accent colour for interactive elements — selected radio, Privacy link, field cursor. Defaults
    /// to the brand colour. ARGB.
    public var accentColor: UInt32
    /// Content colour shown on top of the accent colour, as ARGB.
    public var accentColorContrast: UInt32
    /// Corner radius for inputs / buttons, in points.
    public var borderRadius: CGFloat
    /// Any font family name; `nil` uses the system font.
    public var fontFamily: String?
    /// The sheet's background fill, as ARGB. `nil` ⇒ transparent — the sheet sits on the host app's
    /// background (the default). When set, the sheet paints this colour.
    public var surfaceColor: UInt32?
    /// Primary text colour in the sheet (labels, headers, card text), as ARGB. `nil` uses the
    /// system's primary text colour (the default).
    public var onSurfaceColor: UInt32?
    /// Colour of card-field borders and dividers, as ARGB. `nil` uses the default hairline colour.
    public var outlineColor: UInt32?

    public init(
        theme: AppearanceTheme = .system,
        brandColor: UInt32 = 0xFF33E39A,
        brandColorContrast: UInt32 = 0xFF021A1B,
        accentColor: UInt32 = 0xFF33E39A,
        accentColorContrast: UInt32 = 0xFF021A1B,
        borderRadius: CGFloat = 8,
        fontFamily: String? = nil,
        surfaceColor: UInt32? = nil,
        onSurfaceColor: UInt32? = nil,
        outlineColor: UInt32? = nil
    ) {
        self.theme = theme
        self.brandColor = brandColor
        self.brandColorContrast = brandColorContrast
        self.accentColor = accentColor
        self.accentColorContrast = accentColorContrast
        self.borderRadius = borderRadius
        self.fontFamily = fontFamily
        self.surfaceColor = surfaceColor
        self.onSurfaceColor = onSurfaceColor
        self.outlineColor = outlineColor
    }
}
