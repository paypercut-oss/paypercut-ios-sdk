#if canImport(UIKit) && canImport(BasisTheoryElements)
import XCTest
import UIKit
@testable import Paypercut

/// Runs on iOS (the theme is UIKit-based).
final class PlaceholderColorTests: XCTestCase {
    private let light = UITraitCollection(userInterfaceStyle: .light)
    private let dark = UITraitCollection(userInterfaceStyle: .dark)

    private func rgba(_ color: UIColor, _ traits: UITraitCollection) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a]
    }

    private func assertDimmed(_ placeholder: UIColor, from text: UIColor, in traits: UITraitCollection, file: StaticString = #filePath, line: UInt = #line) {
        let p = rgba(placeholder, traits), t = rgba(text, traits)
        for i in 0..<3 { XCTAssertEqual(p[i], t[i], accuracy: 0.001, "rgb", file: file, line: line) }
        XCTAssertEqual(p[3], t[3] * 0.45, accuracy: 0.001, "alpha", file: file, line: line)
    }

    func testOpacityIs45Percent() {
        XCTAssertEqual(PaypercutTheme.placeholderOpacity, 0.45)
    }

    func testDefaultPlaceholderFollowsLightAndDark() {
        let theme = PaypercutTheme(appearance: Appearance())
        XCTAssertEqual(theme.textUIColor, .label)
        assertDimmed(theme.placeholderUIColor, from: .label, in: light)
        assertDimmed(theme.placeholderUIColor, from: .label, in: dark)
        XCTAssertNotEqual(rgba(theme.placeholderUIColor, light)[0], rgba(theme.placeholderUIColor, dark)[0], accuracy: 0.1)
    }

    func testCustomTextColourDrivesPlaceholder() {
        let theme = PaypercutTheme(appearance: Appearance(onSurfaceColor: 0xFF112233))
        let text = UIColor(argb: 0xFF112233)
        assertDimmed(theme.placeholderUIColor, from: text, in: light)
        assertDimmed(theme.placeholderUIColor, from: text, in: dark)
        XCTAssertEqual(rgba(theme.placeholderUIColor, light)[3], 0.45, accuracy: 0.001)
    }

    func testTranslucentTextColourIsDimmedFurther() {
        let theme = PaypercutTheme(appearance: Appearance(onSurfaceColor: 0x80FFFFFF))
        XCTAssertEqual(rgba(theme.placeholderUIColor, light)[3], (128.0 / 255) * 0.45, accuracy: 0.002)
    }

    @MainActor
    func testCardFieldGetsTextAndPlaceholderColours() throws {
        let theme = PaypercutTheme(appearance: Appearance(onSurfaceColor: 0xFF112233))
        let field = UITextField()
        field.placeholder = "Card number"
        BTElementField.applyColors(to: field, theme: theme)
        BTElementField.applyColors(to: field, theme: theme)
        XCTAssertEqual(field.attributedPlaceholder?.string, "Card number")
        let color = field.attributedPlaceholder?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        assertDimmed(try XCTUnwrap(color), from: UIColor(argb: 0xFF112233), in: light)
        XCTAssertEqual(rgba(try XCTUnwrap(field.textColor), light)[3], 1, accuracy: 0.001)
    }
}
#endif
